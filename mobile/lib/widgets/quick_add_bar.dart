import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/stock_check.dart';
import '../theme.dart';
import 'remeasure_on_fonts_load.dart';
import 'snack.dart';

/// 候補を押してから、この時間は並びを変えない
const quickAddOrderHold = Duration(seconds: 10);

/// 「よく買う物」の候補。タップで前回と同じ内容をすぐ追加し、長押しで候補から外す。
/// ホームの下の帯（横に1列）と追加画面（折り返し）の両方で使う。
class QuickAddBar extends StatefulWidget {
  const QuickAddBar({
    super.key,
    required this.store,
    required this.quickAdd,
    this.singleLine = false,
    this.enabled = true,
  });

  final InventoryStore store;
  final QuickAddStore quickAdd;

  /// true なら横にスクロールする1列（ホームの下の帯用）
  final bool singleLine;

  /// false なら押せない（追加画面で保存中など）
  final bool enabled;

  @override
  State<QuickAddBar> createState() => _QuickAddBarState();
}

class _QuickAddBarState extends State<QuickAddBar> {
  /// この画面でワンタップ追加した回数（名前ごと）。チップに ✓ と ×n を付ける
  final Map<String, int> _added = {};
  bool _busy = false;

  /// 最後にこの候補を押した時刻と、そのときの並び（[_ordered]）
  DateTime? _lastTap;
  List<String> _order = const [];

  /// 押した物は次から先頭に来るが、押した直後に並べ替えると、二度触れたときに隣の物まで入ってしまう。
  /// [quickAddOrderHold] のあいだは並びを変えず、新しい物は後ろに足す
  List<QuickAddTemplate> _ordered(List<QuickAddTemplate> list) {
    final last = _lastTap;
    if (last != null && DateTime.now().difference(last) < quickAddOrderHold) {
      final byName = {for (final t in list) t.name: t};
      final kept = [for (final name in _order) ?byName.remove(name)];
      return [...kept, ...byName.values];
    }
    _order = [for (final t in list) t.name];
    return list;
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  void _snack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    showAppSnack(context, message, action: action);
  }

  Future<void> _add(QuickAddTemplate t) async {
    final input = t.toInput(_today);
    setState(() {
      _busy = true;
      _lastTap = DateTime.now();
    });
    try {
      final outcome = await widget.store.addOrMerge(input);
      final previous = await widget.quickAdd.record(input);
      if (!mounted) return;
      setState(() => _added.update(t.name, (n) => n + 1, ifAbsent: () => 1));
      final expiry = input.expiryDate == null
          ? '期限なし'
          : '期限 ${formatDateJa(input.expiryDate!)}';
      final added = '${formatQuantity(input.quantity)}${input.unit}';
      // 期限の違う前の分が家にあれば知らせる（F-030①：先に使う・片付けるのを忘れない）
      final older = olderStockNote(outcome.others, _today);
      _snack(
        (outcome.merged
                ? '「${t.name}」を$added足しました（合計 ${outcome.item.quantityLabel}・$expiry）'
                : '「${t.name}」を追加しました（$added・$expiry）') +
            (older == null ? '' : '。$older'),
        action: SnackBarAction(
          label: '取り消す',
          onPressed: () => _undo(t.name, outcome, previous),
        ),
      );
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo(
    String name,
    QuickAddOutcome outcome,
    QuickAddTemplate? previous,
  ) async {
    try {
      await widget.store.undoQuickAdd(outcome);
      await widget.quickAdd.undo(name, previous);
      if (!mounted) return;
      setState(() {
        final n = (_added[name] ?? 1) - 1;
        if (n <= 0) {
          _added.remove(name);
        } else {
          _added[name] = n;
        }
      });
      _snack('「$name」の追加を取り消しました');
    } on ApiException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _confirmForget(QuickAddTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${t.name}」を候補から外しますか？'),
        content: const Text('家族みんなの「よく買う物」と買い物リストに出なくなります。在庫はそのままです。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('外す'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.quickAdd.forget(t.name);
    _snack(
      '「${t.name}」を候補から外しました',
      action: SnackBarAction(
        label: '元に戻す',
        onPressed: () => widget.quickAdd.undo(t.name, t),
      ),
    );
  }

  Widget _chip(QuickAddTemplate t) {
    final n = _added[t.name];
    return Semantics(
      onLongPressHint: '候補から外す',
      child: GestureDetector(
        onLongPress: () => _confirmForget(t),
        child: RemeasureOnFontsLoad(child: ActionChip(
          key: ValueKey('quick-add-${t.name}'),
          avatar: n != null
              ? const Icon(Icons.check, size: 18)
              : Text(Category.of(t.category).emoji),
          label: Text(n != null && n > 1 ? '${t.name} ×$n' : t.name),
          onPressed: (_busy || !widget.enabled) ? null : () => _add(t),
        )),
      ),
    );
  }

  /// ホームの下の帯のボタン。入れた物には ✓ と ×n を付ける
  Widget _bandButton(QuickAddTemplate t) {
    final n = _added[t.name];
    final color = ShelfColors.of(context).onBand;
    return Semantics(
      onLongPressHint: '候補から外す',
      child: RemeasureOnFontsLoad(child: OutlinedButton(
        key: ValueKey('quick-add-${t.name}'),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          // 追加の通信中（押せないあいだ）も色を変えない。帯がちらつかないように
          disabledForegroundColor: color,
          side: BorderSide(color: color, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: const Size(48, 48),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        onPressed: (_busy || !widget.enabled) ? null : () => _add(t),
        onLongPress: _busy ? null : () => _confirmForget(t),
        child: Text(
          [if (n != null) '✓', t.name, if (n != null && n > 1) '×$n'].join(' '),
          semanticsLabel: '「${t.name}」を追加${n == null ? '' : '（$n回追加しました）'}',
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.quickAdd,
      builder: (context, _) {
        final list = _ordered(widget.quickAdd.suggestions());
        if (list.isEmpty) return const SizedBox.shrink();
        if (widget.singleLine) {
          return SingleChildScrollView(
            key: const ValueKey('home-quick-add'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                for (final t in list)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _bandButton(t),
                  ),
              ],
            ),
          );
        }
        final textTheme = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('よく買う物', style: textTheme.labelLarge),
              const SizedBox(height: 2),
              Text(
                'タップすると前回と同じ内容ですぐ追加します（長押しで候補から外す）',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final t in list) _chip(t)],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
            ],
          ),
        );
      },
    );
  }
}
