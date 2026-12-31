import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/shopping_list.dart';
import '../state/stock_check.dart';
import '../widgets/item_tile.dart' show isStackedText;
import '../widgets/snack.dart';

/// 買い物リスト（F-005 段階1）。
/// 「よく買う物」の履歴と家族の在庫を比べて、切らしている物・残りわずかな物を出す。
/// 店で「買った」を押すと、前回と同じ内容でそのまま在庫に入る（帰ってからの登録が要らない）。
class ShoppingScreen extends StatefulWidget {
  const ShoppingScreen({super.key, required this.store, required this.quickAdd});

  final InventoryStore store;
  final QuickAddStore quickAdd;

  @override
  State<ShoppingScreen> createState() => _ShoppingScreenState();
}

class _ShoppingScreenState extends State<ShoppingScreen> {
  List<ShoppingEntry>? _entries;
  String? _error;
  bool _busy = false;

  /// この画面で「買った」を押した物（名前 → 取り消し用の情報）
  final Map<String, (QuickAddOutcome, QuickAddTemplate?)> _bought = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      // 捨てた物（F-004）は読めなくてもリストは出す（古いサーバー・電波が弱いとき）
      final discardsFuture = widget.store.api
          .fetchDiscardSummary(limit: 100)
          .then<List<DiscardedName>>((d) => d.top, onError: (_) => const <DiscardedName>[]);
      await widget.quickAdd.load();
      // 場所や検索の絞り込みに関係なく、家族の在庫すべてと比べる
      final stock = await widget.store.api.fetchItems();
      final discards = await discardsFuture;
      if (!mounted) return;
      setState(() => _entries = buildShoppingList(widget.quickAdd.all, stock, discards: discards));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  void _snack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    showAppSnack(context, message, action: action);
  }

  Future<void> _buy(ShoppingEntry e) async {
    // 捨てた分を引いた「少なめの量」の提案があれば、その量で入れる（F-004）
    final base = e.template.toInput(_today);
    final input = ItemInput(
      name: base.name,
      category: base.category,
      quantity: e.buyQuantity,
      unit: base.unit,
      location: base.location,
      expiryDate: base.expiryDate,
    );
    setState(() => _busy = true);
    try {
      final outcome = await widget.store.addOrMerge(input);
      final previous = await widget.quickAdd.record(input);
      if (!mounted) return;
      setState(() => _bought[e.name] = (outcome, previous));
      final expiry = input.expiryDate == null ? '期限なし' : '期限 ${formatDateJa(input.expiryDate!)}';
      final older = olderStockNote(outcome.others, _today);
      _snack(
        '「${e.name}」を在庫に入れました（${formatQuantity(input.quantity)}${input.unit}・$expiry）'
        '${older == null ? '' : '。$older'}',
        action: SnackBarAction(label: '取り消す', onPressed: () => _undo(e)),
      );
    } on ApiException catch (err) {
      _snack(err.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo(ShoppingEntry e) async {
    final bought = _bought[e.name];
    if (bought == null) return;
    try {
      await widget.store.undoQuickAdd(bought.$1);
      await widget.quickAdd.undo(e.name, bought.$2);
      if (!mounted) return;
      setState(() => _bought.remove(e.name));
      _snack('「${e.name}」を買い物リストに戻しました');
    } on ApiException catch (err) {
      _snack(err.message);
    }
  }

  Future<void> _copy(List<ShoppingEntry> entries) async {
    final rest = entries.where((e) => !_bought.containsKey(e.name)).toList();
    await Clipboard.setData(ClipboardData(text: shoppingListText(rest)));
    _snack('買い物リストをコピーしました（${rest.length}品）。LINE などに貼れます');
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: const Text('買い物リスト'),
        actions: [
          // 文字が大きいときは、題名が切れないように説明の下に移す（F-042）
          if (entries != null && entries.isNotEmpty && !isStackedText(context)) _copyButton(entries),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _body(context, entries),
      ),
    );
  }

  Widget _copyButton(List<ShoppingEntry> entries) => TextButton.icon(
        key: const ValueKey('copy-list'),
        onPressed: () => _copy(entries),
        icon: const Icon(Icons.copy),
        label: const Text('コピー'),
      );

  Widget _body(BuildContext context, List<ShoppingEntry>? entries) {
    if (_error != null) {
      return _message(Icons.cloud_off, _error!,
          action: FilledButton.tonal(onPressed: _load, child: const Text('再読み込み')));
    }
    if (entries == null) return const Center(child: CircularProgressIndicator());
    if (entries.isEmpty) {
      return _message(
        Icons.shopping_cart_outlined,
        widget.quickAdd.all.isEmpty
            ? 'まだ履歴がありません\n食材を追加すると、切らした物がここに出ます'
            : '切らしている物はありません',
      );
    }
    final out = entries.where((e) => e.reason == ShoppingReason.outOfStock).toList();
    final low = entries.where((e) => e.reason == ShoppingReason.low).toList();
    final textTheme = Theme.of(context).textTheme;
    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(text, style: textTheme.titleSmall),
        );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            '家族が追加したことがある物のうち、家にない物・少ない物です。'
            '「買った」を押すと前回と同じ内容で在庫に入ります'
            '（最近捨てた物は、捨てた分だけ少なめの量で）。',
            style: textTheme.bodySmall,
          ),
        ),
        if (isStackedText(context))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Align(alignment: AlignmentDirectional.centerStart, child: _copyButton(entries)),
          ),
        if (out.isNotEmpty) ...[
          header('切らしている物（${out.length}）'),
          for (final e in out) _tile(e),
        ],
        if (low.isNotEmpty) ...[
          header('残りわずか（${low.length}）'),
          for (final e in low) _tile(e),
        ],
      ],
    );
  }

  Widget _tile(ShoppingEntry e) {
    final bought = _bought.containsKey(e.name);
    final scheme = Theme.of(context).colorScheme;
    final name = Text(
      e.name,
      style: bought
          ? TextStyle(decoration: TextDecoration.lineThrough, color: scheme.onSurfaceVariant)
          : null,
    );
    const done = Text('在庫に入れました');
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(e.detail),
        if (e.lossNote case final note?)
          Text(
            note,
            key: ValueKey('loss-${e.name}'),
            style: TextStyle(color: scheme.error),
          ),
      ],
    );
    final button = bought
        ? TextButton(onPressed: () => _undo(e), child: const Text('取り消す'))
        : FilledButton.tonal(
            onPressed: _busy ? null : () => _buy(e),
            // 少なめの量を提案しているときは、入る量をボタンに出す
            child: Text(e.suggestedQuantity == null
                ? '買った'
                : '${formatQuantity(e.buyQuantity)}${e.template.unit}買った'),
          );
    // 文字が大きいときは、名前と量が切れ切れにならないようにボタンを下に移す（F-042）
    final large = isStackedText(context);
    return ListTile(
      key: ValueKey('shopping-${e.name}'),
      leading: CircleAvatar(
        backgroundColor: scheme.surfaceContainerHighest,
        child: Text(Category.of(e.template.category).emoji, style: const TextStyle(fontSize: 20)),
      ),
      title: name,
      subtitle: large
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 押したあとも同じ高さにして、下の「買った」をずらさない
                IndexedStack(index: bought ? 1 : 0, children: [detail, done]),
                const SizedBox(height: 8),
                button,
              ],
            )
          : (bought ? done : detail),
      isThreeLine: !large && !bought && e.lossNote != null,
      trailing: large ? null : button,
    );
  }

  Widget _message(IconData icon, String text, {Widget? action}) {
    final scheme = Theme.of(context).colorScheme;
    // 引っぱって再読み込みできるようにスクロールできる形にする
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 48),
        Icon(icon, size: 56, color: scheme.outline),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 16), Center(child: action)],
      ],
    );
  }
}
