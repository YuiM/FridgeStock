import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../widgets/quick_add_bar.dart';

/// 追加・編集画面。保存・削除に成功したらスナックバー用のメッセージを返して閉じる。
class ItemFormScreen extends StatefulWidget {
  const ItemFormScreen({super.key, required this.store, this.item, this.quickAdd});

  final InventoryStore store;

  /// よく買う物の履歴。null なら候補を出さない
  final QuickAddStore? quickAdd;

  /// null なら新規追加
  final Item? item;

  @override
  State<ItemFormScreen> createState() => _ItemFormScreenState();
}

class _ItemFormScreenState extends State<ItemFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _quantity;
  late final TextEditingController _unit;
  late final TextEditingController _note;
  late String _category;
  late StorageLocation _location;
  DateTime? _expiry;
  bool _saving = false;

  bool get _isEdit => widget.item != null;

  static const _unitSuggestions = ['個', '本', 'パック', '袋', 'g', '枚', '玉'];

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _name = TextEditingController(text: item?.name ?? '');
    _quantity = TextEditingController(text: formatQuantity(item?.quantity ?? 1));
    _unit = TextEditingController(text: item?.unit ?? '個');
    _note = TextEditingController(text: item?.note ?? '');
    _category = item?.category ?? 'other';
    _location = item?.location ?? StorageLocation.fridge;
    _expiry = item?.expiryDate;
  }

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    _unit.dispose();
    _note.dispose();
    super.dispose();
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  void _stepQuantity(double delta) {
    final current = double.tryParse(_quantity.text) ?? 0;
    final next = (current + delta).clamp(0, 9999).toDouble();
    setState(() => _quantity.text = formatQuantity(next));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _expiry ?? _today,
      firstDate: _today.subtract(const Duration(days: 365)),
      lastDate: _today.add(const Duration(days: 365 * 5)),
    );
    if (picked != null) setState(() => _expiry = picked);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final input = ItemInput(
      name: _name.text.trim(),
      category: _category,
      quantity: double.parse(_quantity.text),
      unit: _unit.text.trim(),
      location: _location,
      expiryDate: _expiry,
      note: _note.text,
    );
    try {
      if (_isEdit) {
        await widget.store.update(widget.item!.id, input);
      } else {
        await widget.store.add(input);
        await widget.quickAdd?.record(input);
      }
      if (mounted) {
        Navigator.of(context).pop(_isEdit ? '「${input.name}」を更新しました' : '「${input.name}」を追加しました');
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final item = widget.item!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('削除しますか？'),
        content: Text('「${item.name}」を在庫から削除します。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('キャンセル')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('削除')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      await widget.store.remove(item.id);
      if (mounted) Navigator.of(context).pop('「${item.name}」を削除しました');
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
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? '食材を編集' : '食材を追加'),
        actions: [
          if (_isEdit)
            IconButton(
              tooltip: '削除',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!_isEdit && widget.quickAdd != null)
              QuickAddBar(store: widget.store, quickAdd: widget.quickAdd!, enabled: !_saving),
            TextFormField(
              controller: _name,
              // よく買う物があるときは、キーボードで候補を隠さない
              autofocus: !_isEdit && (widget.quickAdd?.suggestions().isEmpty ?? true),
              decoration: const InputDecoration(labelText: '名前', hintText: '例: 牛乳'),
              textInputAction: TextInputAction.next,
              validator: (v) => (v == null || v.trim().isEmpty) ? '名前を入力してください' : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'カテゴリ'),
              items: [
                for (final c in Category.all)
                  DropdownMenuItem(value: c.key, child: Text('${c.emoji}  ${c.label}')),
              ],
              onChanged: (v) => setState(() => _category = v ?? 'other'),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton.filledTonal(
                  tooltip: '1減らす',
                  onPressed: () => _stepQuantity(-1),
                  icon: const Icon(Icons.remove),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _quantity,
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(labelText: '数量'),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    validator: (v) {
                      final q = double.tryParse(v ?? '');
                      if (q == null || q < 0) return '0以上の数値';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: '1増やす',
                  onPressed: () => _stepQuantity(1),
                  icon: const Icon(Icons.add),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 96,
                  child: TextFormField(
                    controller: _unit,
                    decoration: const InputDecoration(labelText: '単位'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final u in _unitSuggestions)
                  ActionChip(
                    label: Text(u),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _unit.text = u),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Text('保管場所', style: textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<StorageLocation>(
              showSelectedIcon: false,
              segments: [
                for (final l in StorageLocation.values)
                  ButtonSegment(value: l, label: Text(l.label, softWrap: false)),
              ],
              selected: {_location},
              onSelectionChanged: (s) => setState(() => _location = s.first),
            ),
            const SizedBox(height: 24),
            Text('賞味・消費期限', style: textTheme.labelLarge),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event),
              title: Text(_expiry == null ? '期限なし' : formatDateJa(_expiry!)),
              onTap: _pickDate,
              trailing: _expiry == null
                  ? TextButton(onPressed: _pickDate, child: const Text('選択'))
                  : IconButton(
                      tooltip: '期限をクリア',
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() => _expiry = null),
                    ),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final (label, days) in const [
                  ('今日', 0),
                  ('3日後', 3),
                  ('1週間後', 7),
                  ('2週間後', 14),
                  ('1ヶ月後', 30),
                ])
                  ActionChip(
                    label: Text(label),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _expiry = _today.add(Duration(days: days))),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            TextFormField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'メモ（任意）'),
              maxLines: 2,
            ),
            const SizedBox(height: 32),
            FilledButton.icon(
              key: const ValueKey('save-button'),
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check),
              label: Text(_isEdit ? '保存' : '追加'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
          ],
        ),
      ),
    );
  }
}
