import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../models/meal_ideas.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/session_store.dart';
import '../state/stock_check.dart';
import '../theme.dart';
import '../widgets/expiry_shelf.dart';
import '../widgets/home_band.dart';
import '../widgets/item_tile.dart';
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

/// 「作った」の画面を閉じてからこの時間は、ホームの押下を受け流す（閉じる動きの 200ms より長く）
const cookedTapPause = Duration(milliseconds: 600);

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
  final _scroll = ScrollController();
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

  /// 最後の1つを使っている・捨てている通信中の在庫（二度押しで2回送らないように）
  final _finishing = <String>{};

  /// 「作った」の画面を閉じた直後（[cookedTapPause]）は、ホームのどこを押しても何も起きない。
  /// 「○品を減らす」の二度押しが、閉じる途中に下の行の「使った」に当たらないように
  Timer? _cookedPause;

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
    _cookedPause?.cancel();
    _lifecycle.dispose();
    _debounce?.cancel();
    _searchController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _searching => store.query.trim().isNotEmpty;

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _setQuery(q));
  }

  void _setQuery(String q) {
    if (!mounted) return;
    // 一覧の下のほうを見ていても、答えが見えるように上へ戻す
    if (_scroll.hasClients) _scroll.jumpTo(0);
    store.setQuery(q);
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    _setQuery('');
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
    } else if (result is OpenRequest && item != null) {
      await _markOpened(item, onlyOne: result.onlyOne);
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

  /// 開けた（F-043）。期限を、開けてからの目安まで縮める
  Future<void> _markOpened(Item item, {required bool onlyOne}) async {
    try {
      final o = await store.open(item, onlyOne: onlyOne);
      final what = o.splitId == null ? '「${item.name}」' : '開けた「${item.name}」1${item.unit}';
      final keep = item.location == StorageLocation.pantry ? '。開けたら冷蔵庫に入れましょう' : '';
      _showSnack(
        '$whatの期限を ${o.expiry.month}/${o.expiry.day} にしました$keep',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoOpened(o)),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  Future<void> _undoOpened(OpenOutcome o) async {
    try {
      await store.undoOpen(o);
      _showSnack('「${o.before.name}」の期限を元に戻しました');
    } on ApiException catch (e) {
      _showSnack(e.message);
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

  /// 数量が古いかもしれないあいだは「作った」を出さない（F-050）
  OnCooked? get _onCooked => store.unsure ? null : _cook;

  /// 献立を作った（F-006 段階2）。使った物をまとめて減らす
  Future<void> _cook(MealIdea idea, List<({Item item, double amount})> uses) async {
    _cookedPause?.cancel();
    setState(() {
      _cookedPause = Timer(cookedTapPause, () => setState(() => _cookedPause = null));
    });
    // 行の「使った」「捨てた」で、いま無くなるところの物は二重に減らさない
    final mine = [for (final u in uses) if (_finishing.add(u.item.id)) u];
    if (mine.isEmpty) return;
    // 消えた行は同じ場所に残す（F-035）。上の行から順に用意する（下の行は、上の行の次に置くため）
    final ids = {for (final u in mine) u.item.id};
    final rows = [for (final i in store.items) if (ids.contains(i.id)) _prepareGone(i, '使い切りました')];
    var used = const <UsedStock>[];
    try {
      final outcome = await store.cook(mine);
      used = outcome.used;
      _showSnack(
        [
          if (used.isNotEmpty) '${idea.name}：${used.map((u) => u.label).join('、')}',
          if (outcome.missing.isNotEmpty)
            '${outcome.missing.map((n) => '「$n」').join()}はもう在庫になかったので、減らしていません',
        ].join('。'),
        action: _undoCookAction(used),
      );
    } on CookFailure catch (e) {
      used = e.used;
      _showSnack(
        [if (used.isNotEmpty) used.map((u) => u.label).join('、'), e.message].join('。'),
        action: _undoCookAction(used),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    } finally {
      _finishing.removeAll(ids);
      for (final r in rows) {
        _settleGone(r, gone: used.any((u) => u.after == null && u.before.id == r.item.id));
      }
    }
  }

  SnackBarAction? _undoCookAction(List<UsedStock> used) =>
      used.isEmpty ? null : SnackBarAction(label: '取り消す', onPressed: () => _undoCook(used));

  Future<void> _undoCook(List<UsedStock> used) async {
    try {
      await store.undoCook(used);
      for (final u in used) {
        _dropGone(u.before);
      }
      _showSnack('${used.map((u) => '「${u.before.name}」').join()}を元に戻しました');
    } on ApiException catch (e) {
      _showSnack(e.message);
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
      child: AbsorbPointer(absorbing: _cookedPause != null, child: _buildScaffold(context)),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: widget.session,
          builder: (context, _) => Text(
            widget.session.household?.name ?? '冷蔵庫の在庫',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
        ),
        actions: [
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
      bottomNavigationBar: ListenableBuilder(
        listenable: store,
        builder: (context, _) => HomeBand(
          store: store,
          quickAdd: widget.quickAdd,
          showQuickAdd: !_searching,
          // 検索して家になかったときは、打った名前を入れて開く（打ち直さなくてよいように）
          onAdd: () => _openForm(null, store.stockCheck?.inStock == false ? store.query.trim() : null),
        ),
      ),
      body: SnackTapGuard(
        child: Column(
          children: [
            _SearchField(controller: _searchController, onChanged: _onSearchChanged, onClear: _clearSearch),
            Expanded(child: ListenableBuilder(listenable: store, builder: (context, _) => _buildList(context))),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    return RefreshIndicator(
      // 引っぱって更新：在庫と一緒に、家族の「よく買う物」も読み直す
      onRefresh: () => Future.wait([store.refresh(keepOnFailure: true), widget.quickAdd?.refresh() ?? Future.value()]),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          // 検索中は場所のチップを出さず、答えを検索欄のすぐ下に置く。場所で絞り込んだままなら、答えの中で知らせる
          if (_searching)
            const SliverToBoxAdapter(child: SizedBox(height: 12))
          else
            SliverToBoxAdapter(
              child: _LocationFilter(
                selected: store.locationFilter,
                onSelected: store.setLocationFilter,
              ),
            ),
          // 絞り込みのチップより下に出す（上に出すとチップがずれ、続けて押すとカードに当たる）。
          // 場所で絞り込んでいるあいだは、ほかの場所の期限が近い物も知らせる（F-006）。使い切った直後の行を残しているあいだは
          // カードも変えない（高さが変わって一覧がずれないように。F-035）
          if (!_searching && store.error == null && !store.hideList && store.locationFilter != null)
            SliverToBoxAdapter(
              child: UseSoonCard(
                stock: [...store.all, for (final g in _visibleGone) g.item],
                today: DateTime.now(),
                onCooked: _onCooked,
              ),
            ),
          if (store.loading && (store.hideList || store.items.isEmpty && store.stockCheck == null))
            const SliverToBoxAdapter(child: LinearProgressIndicator()),
          ..._buildBody(context),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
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
    // 在庫を変える前の一覧かもしれないあいだは、読めるまで出さない（上の線で読み込み中と分かる）
    if (store.hideList) return const [];
    // 検索中は、まず「家にある？」に答える（F-030②：店で重複して買わない・買い忘れない）
    // 使い切った直後の行を残しているあいだは、答えも変えない（高さが変わって、二度押しが答えの中のボタンに当たるため。F-038）
    final kept = [for (final g in _visibleGone) if (g.query == store.query) g.item];
    final check = store.stockCheck == null || kept.isEmpty
        ? store.stockCheck
        : checkStock(store.query, [...store.all, ...kept]);
    final header = check == null
        ? null
        : SliverToBoxAdapter(
            child: _StockAnswer(
              check: check,
              filter: store.locationFilter,
              history: check.inStock ? null : historyFor(check.query, widget.quickAdd?.all ?? const []),
              discards: store.discards,
              onShowAll: () => store.setLocationFilter(null),
              onBuy: _buying ? null : _buy,
              onRegister: () => _openForm(null, check.query),
            ),
          );
    // 読み直せなかったときは、一覧と答えを残したまま、いつの内容かを答えのすぐ下で知らせる
    final stale = store.stale
        ? SliverToBoxAdapter(
            child: _StaleNote(
              loadedAt: store.loadedAt!,
              onRetry: store.loading ? null : () => store.refresh(keepOnFailure: true),
            ),
          )
        : null;
    final rows = _rows();
    if (!store.loading && rows.isEmpty) {
      if (header != null) return [header, ?stale];
      final filtered = store.locationFilter != null;
      return [
        ?stale,
        SliverFillRemaining(
          hasScrollBody: false,
          child: _Message(
            icon: Icons.kitchen_outlined,
            text: filtered ? '条件に合う食材はありません' : 'まだ食材がありません\n下の「追加」から入れましょう',
          ),
        ),
      ];
    }
    final today = DateTime.now();
    // 献立のヒントは、早めに使う棚のうち下の段に1回だけ出す（検索中・絞り込み中は出さない）
    final hintShelf = _searching || store.locationFilter != null
        ? null
        : rows.map((r) => ExpiryShelf.of(r.item, today)).where((s) => s.useSoon).lastOrNull;
    return [
      ?header,
      ?stale,
      for (final shelf in ExpiryShelf.values)
        ..._buildShelf(shelf, [for (final r in rows) if (ExpiryShelf.of(r.item, today) == shelf) r], today, hintShelf),
    ];
  }

  /// 棚1段：札・食材の行・（早めに使う棚なら）献立のヒント・棚板
  List<Widget> _buildShelf(
    ExpiryShelf shelf,
    List<({Item item, _GoneRow? gone})> rows,
    DateTime today,
    ExpiryShelf? hintShelf,
  ) {
    if (rows.isEmpty) return const [];
    return [
      SliverToBoxAdapter(child: ShelfTag(key: ValueKey('shelf-${shelf.name}'), shelf: shelf)),
      SliverList.separated(
        itemCount: rows.length,
        separatorBuilder: (context, _) => ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Divider(height: 1, indent: 16, endIndent: 16, color: ShelfColors.of(context).edge),
        ),
        itemBuilder: (context, i) {
          final (:item, :gone) = rows[i];
          if (gone != null) {
            return GoneTile(key: ValueKey('gone-${item.id}'), item: item, today: today, message: gone.message);
          }
          return ItemTile(
            key: ValueKey(item.id),
            item: item,
            today: today,
            onTap: store.unsure ? null : () => _openForm(item),
            onConsume: store.unsure ? null : () => _consume(item),
            onDiscard: store.unsure ? null : () => _discard(item),
          );
        },
      ),
      if (shelf == hintShelf)
        SliverToBoxAdapter(
          // 使い切った直後の行を残しているあいだは、ヒントも変えない（高さが変わって一覧がずれないように。F-035）
          child: MealHintRow(stock: [...store.all, for (final g in _visibleGone) g.item], today: today, onCooked: _onCooked),
        ),
      const SliverToBoxAdapter(child: ShelfEdge()),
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

/// 読み直せなかったときの知らせ。古い内容を最新のように見せない
class _StaleNote extends StatelessWidget {
  const _StaleNote({required this.loadedAt, required this.onRetry});

  final DateTime loadedAt;

  /// null なら押せない（読み直しの途中）
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final sameDay = now.year == loadedAt.year && now.month == loadedAt.month && now.day == loadedAt.day;
    final time = '${sameDay ? '' : '${loadedAt.month}/${loadedAt.day} '}'
        '${loadedAt.hour}:${loadedAt.minute.toString().padLeft(2, '0')}';
    return Padding(
      key: const ValueKey('stale-note'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              '$timeの時点の内容です。最新ではないかもしれません',
              style: TextStyle(fontSize: 14, height: 1.5, color: Theme.of(context).colorScheme.onSurface),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
            onPressed: onRetry,
            child: Text(onRetry == null ? '読み込み中' : '再読み込み'),
          ),
        ],
      ),
    );
  }
}

/// いつも上に出しておく検索欄（docs/design.md：家にあるかを、いちばん先に）
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged, required this.onClear});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 文字が大きいときは、欄に入りきるように短く言う
    final large = MediaQuery.textScalerOf(context).scale(16) / 16 > stackedTextScale;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: scheme.primary, width: 2),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          key: const ValueKey('home-search'),
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          decoration: InputDecoration(
            hintText: large ? '家にある？' : '家にある？ 名前でさがす',
            hintStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.normal, color: scheme.onSurfaceVariant),
            prefixIcon: Icon(Icons.search, color: scheme.onSurface),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '検索を消す',
                    icon: Icon(Icons.close, color: scheme.onSurface),
                    onPressed: onClear,
                  ),
            filled: true,
            fillColor: scheme.surface,
            constraints: const BoxConstraints(minHeight: 52),
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            enabledBorder: border,
            focusedBorder: border,
          ),
        ),
      ),
    );
  }
}

/// 検索したときの「家にある？」の答え（F-030②）。
/// 家にあれば合計と一番近い期限、場所で絞り込んでいて見えていない物があれば知らせる。
/// 家になければはっきり「家にありません」と言い、前回の内容でそのまま「買った」を押せる
class _StockAnswer extends StatelessWidget {
  const _StockAnswer({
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
    final hidden = check.hiddenBy(filter);
    final t = history;
    // 最近捨てた物なら一言（買いすぎないように。F-004）
    final discarded = t == null
        ? null
        : discards?.top.where((d) => d.name.trim().toLowerCase() == t.name.trim().toLowerCase()).firstOrNull;
    final inStock = check.inStock;
    final colors = ShelfColors.of(context);
    final foreground = inStock ? colors.onBand : scheme.onSurface;
    final lines = [
      check.amount,
      check.nearestExpiry(DateTime.now()),
      if (!inStock && t != null)
        '${t.name}：${lastBoughtLabel(t)}'
            '${discarded == null ? '' : '・この${discards!.days}日で${discarded.times}回捨てています'}',
      if (hidden > 0) '「${filter!.label}」だけを表示しているので、ほかの場所の$hidden件は下に出ていません',
    ].nonNulls;
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    const buttonText = TextStyle(fontSize: 17, fontWeight: FontWeight.bold);
    return Container(
      key: const ValueKey('stock-check'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      decoration: BoxDecoration(
        color: inStock ? colors.band : scheme.surface,
        border: Border(bottom: BorderSide(color: colors.edge, width: 5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            liveRegion: true,
            // 文字を大きくしている人でも、答えは途中で折らずに1行で見せる
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(
                check.answer,
                style: TextStyle(fontSize: 40, height: 1.25, fontWeight: FontWeight.w900, color: foreground),
              ),
            ),
          ),
          for (final line in lines) ...[
            const SizedBox(height: 4),
            Text(line, style: TextStyle(fontSize: 18, height: 1.5, color: foreground)),
          ],
          if (hidden > 0) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: foreground,
                side: BorderSide(color: foreground, width: 1.5),
                shape: buttonShape,
                minimumSize: const Size(0, 48),
                textStyle: buttonText,
              ),
              onPressed: onShowAll,
              child: const Text('すべての場所で見る'),
            ),
          ],
          if (!inStock) ...[
            const SizedBox(height: 16),
            if (t != null) ...[
              FilledButton(
                key: const ValueKey('stock-check-buy'),
                style: FilledButton.styleFrom(
                  shape: buttonShape,
                  minimumSize: const Size(0, 52),
                  textStyle: buttonText,
                ),
                onPressed: onBuy == null ? null : () => onBuy!(t),
                child: Text('買った（${formatQuantity(t.quantity)}${t.unit}入れる）', textAlign: TextAlign.center),
              ),
              const SizedBox(height: 10),
            ],
            // 前に買ったことがなければ、ここから追加するのが次の1手なので塗りのボタンにする
            if (t == null)
              FilledButton(
                key: const ValueKey('stock-check-register'),
                style: FilledButton.styleFrom(
                  shape: buttonShape,
                  minimumSize: const Size(0, 52),
                  textStyle: buttonText,
                ),
                onPressed: onRegister,
                child: Text('「${check.query.trim()}」を追加する', textAlign: TextAlign.center),
              )
            else
              OutlinedButton(
                key: const ValueKey('stock-check-register'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.primary,
                  side: BorderSide(color: scheme.primary, width: 1.5),
                  shape: buttonShape,
                  minimumSize: const Size(0, 52),
                  textStyle: buttonText,
                ),
                onPressed: onRegister,
                child: const Text('数や期限を変えて入れる', textAlign: TextAlign.center),
              ),
          ],
        ],
      ),
    );
  }
}
