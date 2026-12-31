import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/bulk_add.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../state/stock_check.dart' show olderStockNote;
import '../widgets/snack.dart';

/// まとめて追加した結果。ホームで「取り消す」付きのお知らせに使う
class BulkAddResult {
  BulkAddResult(this.inputs, this.outcomes, this.previousHistory);

  final List<ItemInput> inputs;
  final List<QuickAddOutcome> outcomes;

  /// 「よく買う物」に覚える前の状態（取り消しで戻す）。inputs と同じ並び
  final List<QuickAddTemplate?> previousHistory;

  String get message {
    final names = inputs.map((i) => i.name).toList();
    final shown = names.take(4).join('・');
    final more = names.length > 4 ? ' ほか${names.length - 4}品' : '';
    return '${names.length}品を追加しました（$shown$more）';
  }

  /// まとめて取り消す（在庫と「よく買う物」の両方）
  Future<void> undo(InventoryStore store, QuickAddStore? quickAdd) async {
    await store.undoAll(outcomes);
    if (quickAdd == null) return;
    for (var i = previousHistory.length - 1; i >= 0; i--) {
      await quickAdd.undo(inputs[i].name, previousHistory[i]);
    }
  }
}

/// まとめて追加（F-034 段階1）。名前を並べて打つと、1品ずつの中身（前回と同じ・目安）を
/// 一覧で見せ、外したい物のチェックを外して一度に追加する。
/// 追加したら [BulkAddResult] を返して閉じる。
class BulkAddScreen extends StatefulWidget {
  const BulkAddScreen({super.key, required this.store, this.quickAdd});

  final InventoryStore store;
  final QuickAddStore? quickAdd;

  @override
  State<BulkAddScreen> createState() => _BulkAddScreenState();
}

class _BulkAddScreenState extends State<BulkAddScreen> {
  final _text = TextEditingController();

  /// チェックを外した品（名前をそろえたもの）
  final _skipped = <String>{};
  List<Item>? _stock;
  bool _saving = false;

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _loadStock();
  }

  Future<void> _loadStock() async {
    try {
      final items = await widget.store.api.fetchItems();
      if (mounted) setState(() => _stock = items);
    } on Exception {
      // 読めなくても追加はできる（「家にあります」を出さないだけ）
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// チェックの鍵。同じ名前でも単位が違えば別の品（「牛乳」と「牛乳 1L」）
  static String _key(BulkEntry e) => '${e.name.trim().toLowerCase()}|${e.input.unit}';

  Future<void> _save(List<BulkEntry> chosen) async {
    if (chosen.isEmpty || _saving) return;
    setState(() => _saving = true);
    final inputs = [for (final e in chosen) e.input];
    try {
      final outcomes = await widget.store.addAllOrMerge(inputs);
      final previous = <QuickAddTemplate?>[];
      for (final i in inputs) {
        previous.add(await widget.quickAdd?.record(i));
      }
      if (mounted) Navigator.of(context).pop(BulkAddResult(inputs, outcomes, previous));
    } on BulkAddFailure catch (e) {
      // 途中まで入った分は在庫に残る。「よく買う物」にも覚え、取り消せるようにする。
      // 入らなかった物だけを（数量・単位も）欄に残す
      final done = e.added.length;
      final doneInputs = inputs.take(done).toList();
      final previous = <QuickAddTemplate?>[];
      for (final i in doneInputs) {
        previous.add(await widget.quickAdd?.record(i));
      }
      if (!mounted) return;
      setState(() => _text.text = inputs.skip(done).map(bulkLineFor).join('\n'));
      if (done == 0) {
        _showError(e.message);
      } else {
        final partial = BulkAddResult(doneInputs, e.added, previous);
        showAppSnack(
          context,
          '$done品は追加しました（${doneInputs.map((i) => i.name).join('・')}）。残りは追加できませんでした（${e.message}）。もう一度押してください',
          action: SnackBarAction(
            label: '取り消す',
            onPressed: () async {
              try {
                await partial.undo(widget.store, widget.quickAdd);
                if (mounted) showAppSnack(context, '追加した$done品を取り消しました');
              } on ApiException catch (err) {
                _showError(err.message);
              }
            },
          ),
        );
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final entries = planBulkAdd(_text.text, widget.quickAdd, _today);
    final chosen = entries.where((e) => !_skipped.contains(_key(e))).toList();
    final over = bulkOverLimit(_text.text, widget.quickAdd, _today);
    return Scaffold(
      appBar: AppBar(title: const Text('まとめて追加')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('bulk-text'),
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            keyboardType: TextInputType.multiline,
            decoration: const InputDecoration(
              labelText: '買ってきた物',
              hintText: '牛乳、卵 10個、豆腐',
              helperText: '改行・「、」・空白で区切ります。数量は「卵 10個」「牛乳2本」',
              // 文字が大きくても、書き方の例を途中で切らない（F-042）
              helperMaxLines: 6,
              border: OutlineInputBorder(),
            ),
          ),
          if (over)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '一度に追加できるのは$bulkAddLimit品までです（はじめの$bulkAddLimit品を追加します）',
                style: textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
          const SizedBox(height: 8),
          for (final (i, e) in entries.indexed)
            // 同じ名前で単位が違う2品目は、行の鍵に単位を付ける
            _row(context, e, rowKey: entries.take(i).any((o) => o.name == e.name)
                ? 'bulk-row-${e.name}-${e.input.unit}'
                : 'bulk-row-${e.name}'),
          if (entries.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                '中身は「前回と同じ」か目安です。違っていたら、追加したあと一覧の行から直せます',
                style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('bulk-save'),
            onPressed: _saving || chosen.isEmpty ? null : () => _save(chosen),
            icon: _saving
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.playlist_add_check),
            label: Text(chosen.isEmpty ? '追加する物を入れてください' : '${chosen.length}品を追加'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, BulkEntry e, {required String rowKey}) {
    final scheme = Theme.of(context).colorScheme;
    final key = _key(e);
    final on = !_skipped.contains(key);
    final source = switch (e.source) {
      BulkSource.history => '前回と同じ',
      BulkSource.guide => '目安',
      BulkSource.none => '目安なし',
    };
    // 家にある前の分（F-030①と同じ言い方）。先に使う・片付けるのを忘れない
    final stock = _stock;
    final older = stock == null ? null : olderStockNote(sameFoodInStock(e.name, stock), _today);
    return CheckboxListTile(
      key: ValueKey(rowKey),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      controlAffinity: ListTileControlAffinity.leading,
      value: on,
      onChanged: _saving
          ? null
          : (v) => setState(() => v == true ? _skipped.remove(key) : _skipped.add(key)),
      title: Text('${Category.of(e.input.category).emoji} ${e.name}'),
      subtitle: Text.rich(TextSpan(children: [
        TextSpan(text: '$source：${e.summary(_today)}'),
        if (older != null)
          TextSpan(text: '\n$older', style: TextStyle(color: scheme.tertiary)),
      ])),
    );
  }
}
