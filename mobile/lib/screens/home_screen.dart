import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/session_store.dart';
import '../widgets/item_tile.dart';
import '../widgets/quick_add_bar.dart';
import '../widgets/snack.dart';
import 'household_screen.dart';
import 'item_form_screen.dart';
import 'shopping_screen.dart';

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

  @override
  void initState() {
    super.initState();
    // 前の家族のデータを出さないように捨ててから読み込む
    store.reset();
    store.refresh();
    widget.quickAdd?.load();
  }

  @override
  void dispose() {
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

  Future<void> _openForm([Item? item]) async {
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute(builder: (_) => ItemFormScreen(store: store, item: item, quickAdd: widget.quickAdd)),
    );
    if (!mounted) return;
    if (result is DiscardRequest && item != null) {
      await _discard(item, amount: result.amount);
    } else if (result is String) {
      _showSnack(result);
    }
  }

  /// 捨てた（F-004）。使い切ったのとは別に数え、押し間違いは取り消せる
  Future<void> _discard(Item item, {double? amount}) async {
    try {
      final outcome = await store.discard(item, amount: amount);
      final after = outcome.after;
      _showSnack(
        after == null
            ? '「${item.name}」を捨てた物に記録しました（${item.quantityLabel}）'
            : '「${item.name}」を${formatQuantity(amount ?? 0)}${item.unit}捨てた物に記録しました（残り ${after.quantityLabel}）',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoDiscard(item, outcome)),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  Future<void> _undoDiscard(Item before, DiscardOutcome outcome) async {
    try {
      await store.undoDiscard(before, outcome);
      _showSnack('「${before.name}」を元に戻しました（${before.quantityLabel}）');
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  Future<void> _consume(Item item) async {
    // 1 未満（0.5 本など）はまとめて使い切る
    final amount = item.quantity < 1 ? item.quantity : 1.0;
    try {
      final result = await store.consume(item, amount);
      // 濡れた手・急いでいるときの押し間違いを戻せるようにする（F-018）
      _showSnack(
        result == null
            ? '「${item.name}」を使い切りました'
            : '「${item.name}」残り ${result.quantityLabel}',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undoConsume(item, result)),
      );
    } on ApiException catch (e) {
      _showSnack(e.message);
    }
  }

  Future<void> _undoConsume(Item before, Item? after) async {
    try {
      await store.undoConsume(before, after);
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
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ShoppingScreen(store: store, quickAdd: widget.quickAdd!),
                ),
              ),
            ),
          IconButton(
            tooltip: '家族',
            icon: const Icon(Icons.group_outlined),
            onPressed: () => Navigator.of(context).push(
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
              if (store.discards?.label case final label?)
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
    if (!store.loading && store.items.isEmpty) {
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
      SliverList.separated(
        itemCount: store.items.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
        itemBuilder: (context, i) {
          final item = store.items[i];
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
              child: ChoiceChip(
                avatar: loc == null ? null : Icon(loc.icon, size: 18),
                label: Text(loc?.label ?? 'すべて'),
                selected: selected == loc,
                onSelected: (_) => onSelected(loc),
              ),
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
