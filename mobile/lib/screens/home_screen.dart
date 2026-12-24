import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/session_store.dart';
import '../state/stock_check.dart';
import '../widgets/item_tile.dart';
import '../widgets/quick_add_bar.dart';
import '../widgets/remeasure_on_fonts_load.dart';
import '../widgets/snack.dart';
import '../widgets/use_soon_card.dart';
import 'bulk_add_screen.dart';
import 'household_screen.dart';
import 'item_form_screen.dart';
import 'shopping_screen.dart';

/// 家族の変更を読み直す間隔（F-033）。ホームを開いていて、アプリが前に出ているときだけ
const familySyncInterval = Duration(seconds: 30);

/// 画面に触れてからこの時間は、一定時間ごとの読み直しを待つ（押そうとした行が動かないように。F-035）
const familySyncTouchPause = Duration(seconds: 5);

/// 使い切った・捨てた行を、最後に画面に触れてからこの時間は同じ場所に残す（F-035）
const goneRowHold = Duration(seconds: 3);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store, required this.session, this.quickAdd});

  final InventoryStore store;
  final SessionStore session;

  /// よく買う物の履歴（ホームと追加画面の候補）
  final QuickAddStore? quickAdd;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  InventoryStore get store => widget.store;
  final _searchController = TextEditingController();
  bool _searching = false;
  Timer? _debounce;

  /// 「買った」の通信中（二度押しで2回入らないように）
  bool _buying = false;

  /// 家族の変更を取りに行く（F-033）：アプリに戻ったとき・一定時間ごと
  late final AppLifecycleListener _lifecycle;
  Timer? _syncTimer;

  /// 画面に触れてから [familySyncTouchPause] のあいだ動いているタイマー
  Timer? _touchPause;

  /// 使い切った・捨てた直後の行（F-035）。在庫の id → 残しておく行。在庫にまだあるあいだは出さない
  final _gone = <String, _GoneRow>{};
  Timer? _goneTimer;

  /// 行を残しているあいだ出しておく「この30日で捨てた物」（消える前のもの）
  String? _heldDiscardLabel;

  /// 最後の1つを使っている・捨てている通信中の在庫（二度押しで2回送らないように）
  final _finishing = <String>{};

  @override
  void initState() {
    super.initState();
    // 前の家族のデータを出さないように捨ててから読み込む
    store.reset();
    store.refresh();
    widget.quickAdd?.load();
    // Web 版（家族は iPhone の Safari）では、タブ・アプリを切り替えて戻ったときに onResume が来る
    _lifecycle = AppLifecycleListener(onResume: _syncFromFamily);
    _syncTimer = Timer.periodic(familySyncInterval, (_) => _onSyncTick());
  }

  /// 家族のほかの端末で足した・使った物を読み直す（F-033）。読み込み中の表示は出さない
  void _syncFromFamily() {
    if (!mounted) return;
    store.refreshQuietly();
    widget.quickAdd?.refresh();
  }

  void _onSyncTick() {
    if (!mounted) return;
    // 追加画面・家族画面などを開いているあいだは読まない（戻ったときに読む）
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final state = SchedulerBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    // 触っている最中は行を動かさない
    if (_touchPause?.isActive ?? false) return;
    _syncFromFamily();
  }

  /// ほかの画面から戻ったら、そのあいだの家族の変更を読む
  Future<void> _pushAndSync(Route<void> route) async {
    await Navigator.of(context).push(route);
    _syncFromFamily();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _touchPause?.cancel();
    _goneTimer?.cancel();
    _lifecycle.dispose();
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => store.setQuery(q));
  }

  void _toggleSearch() {
    setState(() => _searching = !_searching);
    if (!_searching && _searchController.text.isNotEmpty) {
      _searchController.clear();
      store.setQuery('');
    }
  }

  Future<void> _openForm([Item? item, String? initialName]) async {
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute(
        builder: (_) => ItemFormScreen(
          store: store,
          item: item,
          quickAdd: widget.quickAdd,
          initialName: initialName,
        ),
      ),
    );
    if (!mounted) return;
    if (result is DiscardRequest && item != null) {
      await _discard(item, amount: result.amount);
    } else if (result is BulkAddResult) {
      _showSnack(
        result.message,
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoBulk(result)),
      );
    } else if (result is String) {
      _showSnack(result);
    }
  }

  /// いま出している行。使い切った直後の行は、消える前と同じ場所（直前にあった行の次）にはさむ
  List<({Item item, _GoneRow? gone})> _rows() {
    final rows = <({Item item, _GoneRow? gone})>[for (final i in store.items) (item: i, gone: null)];
    for (final g in _visibleGone) {
      // 場所の絞り込み・検索を変えたら、並びが変わるので出さない
      if (g.filter != store.locationFilter || g.query != store.query) continue;
      final at = rows.lastIndexWhere((r) => g.above.contains(r.item.id));
      rows.insert(at + 1, (item: g.item, gone: g));
    }
    return rows;
  }

  Iterable<_GoneRow> get _visibleGone {
    if (_gone.isEmpty) return const [];
    final ids = {for (final i in store.all) i.id};
    return _gone.values.where((g) => !ids.contains(g.item.id));
  }

  /// 通信の前に呼ぶ：消えたときに残す行を用意する（一覧の読み直しと同時に出すため）
  _GoneRow _prepareGone(Item item, String message) {
    if (_visibleGone.isEmpty) _heldDiscardLabel = store.discards?.label;
    final row = _GoneRow(
      item: item,
      message: message,
      above: {for (final r in _rows().takeWhile((r) => r.item.id != item.id)) r.item.id},
      filter: store.locationFilter,
      query: store.query,
    );
    return _gone[item.id] = row;
  }

  /// 通信のあとに呼ぶ：本当に消えたなら残し、消えていなければやめる
  void _settleGone(_GoneRow row, {required bool gone}) {
    if (!mounted) return;
    setState(() {
      if (gone) {
        _gone[row.item.id] = row;
      } else if (identical(_gone[row.item.id], row)) {
        _gone.remove(row.item.id);
      }
    });
    if (gone) _holdGone();
  }

  void _holdGone() {
    _goneTimer?.cancel();
    _goneTimer = Timer(goneRowHold, () {
      if (mounted) setState(_gone.clear);
    });
  }

  /// 捨てた（F-004）。使い切ったのとは別に数え、押し間違いは取り消せる
  Future<void> _discard(Item item, {double? amount}) async {
    final all = amount == null || amount >= item.quantity;
    if (all && !_finishing.add(item.id)) return;
    final row = _prepareGone(item, '捨てた物に記録しました');
    var gone = false;
    try {
      final outcome = await store.discard(item, amount: amount);
      final after = outcome.after;
      gone = after == null;
      _showSnack(
        after == null
            ? '「${item.name}」を捨てた物に記録しました（${item.quantityLabel}）'
            : '「${item.name}」を${formatQuantity(amount ?? 0)}${item.unit}捨てた物に記録しました（残り ${after.quantityLabel}）',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoDiscard(item, outcome)),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    } finally {
      if (all) _finishing.remove(item.id);
      _settleGone(row, gone: gone);
    }
  }

  /// 取り消して在庫に戻ったので、残していた行をやめる
  void _dropGone(Item item) {
    if (mounted) setState(() => _gone.remove(item.id));
  }

  Future<void> _undoDiscard(Item before, DiscardOutcome outcome) async {
    try {
      await store.undoDiscard(before, outcome);
      _dropGone(before);
      _showSnack('「${before.name}」を元に戻しました（${before.quantityLabel}）');
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  /// 店で検索して「家にありません」のとき、前回と同じ内容でそのまま在庫に入れる（F-030②）
  Future<void> _buy(QuickAddTemplate t) async {
    final quickAdd = widget.quickAdd;
    if (quickAdd == null || _buying) return;
    final now = DateTime.now();
    final input = t.toInput(DateTime(now.year, now.month, now.day));
    setState(() => _buying = true);
    try {
      final outcome = await store.addOrMerge(input);
      final previous = await quickAdd.record(input);
      final expiry = input.expiryDate == null ? '期限なし' : '期限 ${formatDateJa(input.expiryDate!)}';
      _showSnack(
        '「${t.name}」を在庫に入れました（${formatQuantity(input.quantity)}${input.unit}・$expiry）',
        action: SnackBarAction(
          label: '取り消す',
          onPressed: () async {
            try {
              await store.undoQuickAdd(outcome);
              await quickAdd.undo(t.name, previous);
              _showSnack('「${t.name}」の追加を取り消しました');
            } on ApiException catch (e) {
              _showSnack(e.message);
            }
          },
        ),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    } finally {
      if (mounted) setState(() => _buying = false);
    }
  }

  Future<void> _consume(Item item) async {
    // 1 未満（0.5 本など）はまとめて使い切る
    final amount = item.quantity < 1 ? item.quantity : 1.0;
    final last = item.quantity <= 1;
    if (last && !_finishing.add(item.id)) return;
    final row = _prepareGone(item, '使い切りました');
    var gone = false;
    try {
      final result = await store.consume(item, amount);
      gone = result == null;
      // 濡れた手・急いでいるときの押し間違いを戻せるようにする（F-018）
      _showSnack(
        result == null
            ? '「${item.name}」を使い切りました'
            : '「${item.name}」残り ${result.quantityLabel}',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoConsume(item, result)),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    } finally {
      if (last) _finishing.remove(item.id);
      _settleGone(row, gone: gone);
    }
  }

  Future<void> _undoBulk(BulkAddResult result) async {
    try {
      await result.undo(store, widget.quickAdd);
      _showSnack('まとめて追加した${result.inputs.length}品を取り消しました');
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  Future<void> _undoConsume(Item before, Item? after) async {
    try {
      await store.undoConsume(before, after);
      _dropGone(before);
      _showSnack('「${before.name}」を元に戻しました（${before.quantityLabel}）');
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  void _showSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    showAppSnack(context, message, action: action);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        _touchPause?.cancel();
        _touchPause = Timer(familySyncTouchPause, () {});
        if (_goneTimer?.isActive ?? false) _holdGone();
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '名前で検索',
                  border: InputBorder.none,
                ),
                onChanged: _onSearchChanged,
              )
            : ListenableBuilder(
                listenable: widget.session,
                builder: (context, _) =>
                    Text(widget.session.household?.name ?? '冷蔵庫の在庫'),
              ),
        actions: [
          IconButton(
            tooltip: _searching ? '検索を閉じる' : '検索',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: _toggleSearch,
          ),
          if (widget.quickAdd != null)
            IconButton(
              tooltip: '買い物リスト',
              icon: const Icon(Icons.shopping_cart_outlined),
              onPressed: () => _pushAndSync(
                MaterialPageRoute(
                  builder: (_) => ShoppingScreen(store: store, quickAdd: widget.quickAdd!),
                ),
              ),
            ),
          IconButton(
            tooltip: '家族',
            icon: const Icon(Icons.group_outlined),
            onPressed: () => _pushAndSync(
              MaterialPageRoute(builder: (_) => HouseholdScreen(session: widget.session)),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('追加'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => RefreshIndicator(
          // 引っぱって更新：在庫と一緒に、家族の「よく買う物」も読み直す
          onRefresh: () => Future.wait([store.refresh(), widget.quickAdd?.refresh() ?? Future.value()]),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _SummaryRow(summary: store.summary)),
              // 期限が近い物と献立のヒント（F-006）。使い切った直後の行を残しているあいだは
              // カードも変えない（高さが変わって一覧がずれないように。F-035）
              if (!_searching && store.query.isEmpty && store.error == null)
                SliverToBoxAdapter(
                  child: UseSoonCard(
                    stock: [...store.all, for (final g in _visibleGone) g.item],
                    today: DateTime.now(),
                  ),
                ),
              // 行を残しているあいだは、消える前のまま（初めて捨てたときに行が増えて一覧がずれないように。F-035）
              if (_visibleGone.isEmpty ? store.discards?.label : _heldDiscardLabel case final label?)
                SliverToBoxAdapter(child: _DiscardRow(label: label)),
              SliverToBoxAdapter(
                child: _LocationFilter(
                  selected: store.locationFilter,
                  onSelected: store.setLocationFilter,
                ),
              ),
              // よく買う物はホームからも1タップで追加できる（検索中は出さない）
              if (widget.quickAdd != null && !_searching && store.query.isEmpty)
                SliverToBoxAdapter(
                  child: QuickAddBar(store: store, quickAdd: widget.quickAdd!, singleLine: true),
                ),
              if (store.loading && store.items.isEmpty)
                const SliverToBoxAdapter(child: LinearProgressIndicator()),
              ..._buildBody(context),
              const SliverToBoxAdapter(child: SizedBox(height: 88)),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody(BuildContext context) {
    if (store.error != null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Message(
            icon: Icons.cloud_off,
            text: store.error!,
            action: FilledButton.tonal(
              onPressed: store.refresh,
              child: const Text('再読み込み'),
            ),
          ),
        ),
      ];
    }
    // 検索中は、まず「家にある？」に答える（F-030②：店で重複して買わない・買い忘れない）
    final check = store.stockCheck;
    final header = check == null
        ? null
        : SliverToBoxAdapter(
            child: _StockCheckCard(
              check: check,
              filter: store.locationFilter,
              history: check.inStock ? null : historyFor(check.query, widget.quickAdd?.all ?? const []),
              discards: store.discards,
              onShowAll: () => store.setLocationFilter(null),
              onBuy: _buying ? null : _buy,
              onRegister: () => _openForm(null, check.query),
            ),
          );
    final rows = _rows();
    if (!store.loading && rows.isEmpty) {
      if (header != null) return [header];
      final filtered = store.locationFilter != null || store.query.isNotEmpty;
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Message(
            icon: Icons.kitchen_outlined,
            text: filtered ? '条件に合う食材はありません' : 'まだ食材がありません\n右下の「追加」から登録しましょう',
          ),
        ),
      ];
    }
    final today = DateTime.now();
    return [
      ?header,
      SliverList.separated(
        itemCount: rows.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
        itemBuilder: (context, i) {
          final (:item, :gone) = rows[i];
          if (gone != null) {
            return GoneTile(key: ValueKey('gone-${item.id}'), item: item, message: gone.message);
          }
          return ItemTile(
            key: ValueKey(item.id),
            item: item,
            today: today,
            onTap: () => _openForm(item),
            onConsume: () => _consume(item),
            onDiscard: () => _discard(item),
          );
        },
      ),
    ];
  }
}

/// 使い切った・捨てた直後に、同じ場所に残しておく行（F-035）
class _GoneRow {
  const _GoneRow({
    required this.item,
    required this.message,
    required this.above,
    required this.filter,
    required this.query,
  });

  final Item item;
  final String message;

  /// 消える前に、この行より上にあった在庫の id
  final Set<String> above;

  /// 消えたときの場所の絞り込みと検索
  final StorageLocation? filter;
  final String query;
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.summary});

  final InventorySummary? summary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = summary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          _SummaryCard(label: '在庫', value: s?.total, color: scheme.primary),
          const SizedBox(width: 8),
          _SummaryCard(label: '3日以内', value: s?.expiringSoon, color: Colors.orange.shade800),
          const SizedBox(width: 8),
          _SummaryCard(label: '期限切れ', value: s?.expired, color: scheme.error),
        ],
      ),
    );
  }
}

/// この30日で捨てた物（F-004）。家族みんなが「何をよく捨てるか」に気づけるように
class _DiscardRow extends StatelessWidget {
  const _DiscardRow({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: const ValueKey('discard-summary'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.delete_sweep_outlined, size: 18, color: scheme.error),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.label, required this.value, required this.color});

  final String label;
  final int? value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              Text(
                value?.toString() ?? '–',
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(color: color, fontWeight: FontWeight.bold),
              ),
              Text(label, style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationFilter extends StatelessWidget {
  const _LocationFilter({required this.selected, required this.onSelected});

  final StorageLocation? selected;
  final ValueChanged<StorageLocation?> onSelected;

  @override
  Widget build(BuildContext context) {
    final options = <StorageLocation?>[null, ...StorageLocation.values];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          for (final loc in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: RemeasureOnFontsLoad(child: ChoiceChip(
                avatar: loc == null ? null : Icon(loc.icon, size: 18),
                label: Text(loc?.label ?? 'すべて'),
                selected: selected == loc,
                onSelected: (_) => onSelected(loc),
              )),
            ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: scheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// 検索したときの「家にある？」の答え（F-030②）。
/// 家にあれば合計と一番近い期限、場所で絞り込んでいて見えていない物があれば知らせる。
/// 家になければはっきり「家にありません」と言い、前回の内容でそのまま「買った」を押せる
class _StockCheckCard extends StatelessWidget {
  const _StockCheckCard({
    required this.check,
    required this.filter,
    required this.history,
    required this.discards,
    required this.onShowAll,
    required this.onBuy,
    required this.onRegister,
  });

  final StockCheck check;
  final StorageLocation? filter;
  final QuickAddTemplate? history;
  final DiscardSummary? discards;
  final VoidCallback onShowAll;
  /// null なら押せない（「買った」の通信中）
  final ValueChanged<QuickAddTemplate>? onBuy;
  final VoidCallback onRegister;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hidden = check.hiddenBy(filter);
    final t = history;
    // 最近捨てた物なら一言（買いすぎないように。F-004）
    final discarded = t == null
        ? null
        : discards?.top.where((d) => d.name.trim().toLowerCase() == t.name.trim().toLowerCase()).firstOrNull;
    return Card(
      key: const ValueKey('stock-check'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      color: check.inStock ? scheme.primaryContainer : scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  check.inStock ? Icons.check_circle_outline : Icons.remove_shopping_cart_outlined,
                  color: check.inStock ? scheme.primary : scheme.outline,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    check.label(DateTime.now()),
                    style: text.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (hidden > 0) ...[
              const SizedBox(height: 4),
              Text('「${filter!.label}」で絞り込み中のため、ほかの場所の $hidden件が見えていません', style: text.bodySmall),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: onShowAll, child: const Text('すべての場所で見る')),
              ),
            ],
            if (!check.inStock) ...[
              if (t != null) ...[
                const SizedBox(height: 4),
                Text(
                  '${t.name}：${lastBoughtLabel(t)}'
                  '${discarded == null ? '' : '・この${discards!.days}日で${discarded.times}回捨てています'}',
                  style: text.bodySmall,
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (t != null)
                    FilledButton.icon(
                      key: const ValueKey('stock-check-buy'),
                      onPressed: onBuy == null ? null : () => onBuy!(t),
                      icon: const Icon(Icons.add_shopping_cart),
                      label: Text('買った（${formatQuantity(t.quantity)}${t.unit}）'),
                    ),
                  OutlinedButton(
                    key: const ValueKey('stock-check-register'),
                    onPressed: onRegister,
                    child: Text(t == null ? '「${check.query.trim()}」を登録する' : '内容を変えて登録'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
