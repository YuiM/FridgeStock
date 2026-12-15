import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/food_guide.dart';
import '../models/item.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../widgets/quick_add_bar.dart';

/// 編集画面で「捨てた」を押したときに返す（捨てる処理と取り消しはホームが行う）
class DiscardRequest {
  const DiscardRequest();
}

/// 追加・編集画面。保存・削除に成功したらスナックバー用のメッセージを返して閉じる。
/// 「捨てた」を押したら [DiscardRequest] を返して閉じる。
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

  /// 名前から入れた目安（F-023）。家族の履歴（よく買う物）があればそちら、なければ食材の辞書。
  /// 人が自分で変えた項目は上書きしない。
  _Guess? _guess;
  final _touched = <_Field>{};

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
    if (!_isEdit) _name.addListener(_applyGuess);
  }

  /// 名前が変わったら、カテゴリ・数量・単位・場所・期限の目安を入れ直す（人が変えた項目はそのまま）
  void _applyGuess() {
    final name = _name.text;
    final next = _Guess.of(name, widget.quickAdd);
    if (next == _guess) {
      setState(() {}); // 名前の候補（F-025③）は打つたびに出し直す
      return;
    }
    setState(() {
      _guess = next;
      if (!_touched.contains(_Field.category)) _category = next?.category ?? 'other';
      if (!_touched.contains(_Field.quantity)) {
        _quantity.text = formatQuantity(next?.quantity ?? 1);
      }
      if (!_touched.contains(_Field.unit)) _unit.text = next?.unit ?? '個';
      if (!_touched.contains(_Field.location)) {
        _location = next?.location ?? StorageLocation.fridge;
      }
      if (!_touched.contains(_Field.expiry)) {
        final days = next?.days;
        _expiry = days == null ? null : _today.add(Duration(days: days));
      }
    });
  }

  void _touch(_Field f) => _touched.add(f);

  /// 入力中の名前の候補（F-025③）。家族の履歴（よく買う物）を先に、続けて食材の辞書から。
  /// 「ぎゅ」→ 牛乳・牛肉。打ち終えた名前そのものは出さない。
  List<_NameOption> _nameOptions() {
    if (_isEdit) return const [];
    final q = normalizeFoodName(_name.text);
    if (q.isEmpty) return const [];
    const limit = 6;
    final options = <_NameOption>[];
    final seen = <String>{q};
    bool startsWithQ(String n) => normalizeFoodName(n).startsWith(q);
    for (final t in widget.quickAdd?.all ?? const <QuickAddTemplate>[]) {
      final key = normalizeFoodName(t.name);
      if (seen.contains(key)) continue;
      final guide = FoodGuide.lookup(t.name);
      if (startsWithQ(t.name) || (guide?.names.any(startsWithQ) ?? false)) {
        seen.add(key);
        options.add(_NameOption(t.name, t.category));
        if (options.length >= 3) break; // 辞書の候補も見えるように、履歴は3件まで
      }
    }
    for (final g in FoodGuide.suggest(_name.text, limit: limit + options.length)) {
      if (options.length >= limit) break;
      if (!seen.add(normalizeFoodName(g.name))) continue;
      options.add(_NameOption(g.name, g.category));
    }
    return options;
  }

  void _pickName(String name) {
    _name.value = TextEditingValue(
      text: name,
      selection: TextSelection.collapsed(offset: name.length),
    );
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
    _touch(_Field.quantity);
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
    if (picked != null) {
      _touch(_Field.expiry);
      setState(() => _expiry = picked);
    }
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
        content: Text('「${item.name}」を在庫から削除します。\n傷んだ・期限切れで捨てたときは、編集画面の下の「捨てた」を押すと、捨てた物として数えます。'),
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
              // 目安が入ったら、キーボードの「完了」でそのまま追加できる（下までスクロールしなくてよい）
              textInputAction: _guess != null ? TextInputAction.done : TextInputAction.next,
              onFieldSubmitted: (_) {
                // かなの変換中（「ぎゅうにゅう」を確定する Enter）では追加しない
                if (_guess != null && !_saving && !_name.value.composing.isValid) _save();
              },
              validator: (v) => (v == null || v.trim().isEmpty) ? '名前を入力してください' : null,
            ),
            if (_nameOptions() case final options when options.isNotEmpty)
              Padding(
                key: const ValueKey('name-options'),
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final o in options)
                      ActionChip(
                        key: ValueKey('name-option-${o.name}'),
                        avatar: Text(Category.of(o.category).emoji),
                        label: Text(o.name),
                        visualDensity: VisualDensity.compact,
                        onPressed: _saving ? null : () => _pickName(o.name),
                      ),
                  ],
                ),
              ),
            if (_guess case final g?)
              Padding(
                key: const ValueKey('guess-hint'),
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(Icons.auto_awesome, size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${g.fromHistory ? '前回と同じ' : '目安'}：${g.summary}（変えられます）',
                        style: textTheme.bodySmall,
                      ),
                    ),
                    // 目安のままでよければ、下までスクロールせずに追加できる
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      key: const ValueKey('guess-add'),
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(64, 40),
                      ),
                      child: const Text('追加'),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              // 目安で値が変わったら作り直す（initialValue は最初の1回しか見ないため）
              key: ValueKey('category-$_category'),
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'カテゴリ'),
              items: [
                for (final c in Category.all)
                  DropdownMenuItem(value: c.key, child: Text('${c.emoji}  ${c.label}')),
              ],
              onChanged: (v) {
                _touch(_Field.category);
                setState(() => _category = v ?? 'other');
              },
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
                    onChanged: (_) => _touch(_Field.quantity),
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
                    onChanged: (_) => _touch(_Field.unit),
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
                    onPressed: () {
                      _touch(_Field.unit);
                      setState(() => _unit.text = u);
                    },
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
              onSelectionChanged: (s) {
                _touch(_Field.location);
                setState(() => _location = s.first);
              },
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
                      onPressed: () {
                        _touch(_Field.expiry);
                        setState(() => _expiry = null);
                      },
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
                    onPressed: () {
                      _touch(_Field.expiry);
                      setState(() => _expiry = _today.add(Duration(days: days)));
                    },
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
            if (_isEdit) ...[
              const SizedBox(height: 12),
              // 使い切ったのではなく、傷んだ・期限切れで捨てた（F-004）。食品ロスとして数える
              OutlinedButton.icon(
                key: const ValueKey('discard-button'),
                onPressed: _saving ? null : () => Navigator.of(context).pop(const DiscardRequest()),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('捨てた（傷んだ・期限切れ）'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

enum _Field { category, quantity, unit, location, expiry }

/// 名前の候補（F-025③）
class _NameOption {
  const _NameOption(this.name, this.category);
  final String name;
  final String category;
}

/// 名前から引いた目安。家族の履歴（前回と同じ内容）か、食材の辞書（F-023）
class _Guess {
  const _Guess({
    required this.key,
    required this.fromHistory,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.location,
    required this.days,
  });

  /// 同じ目安かどうかの比較に使う（名前を打ち続けても同じ物なら入れ直さない）
  final String key;
  final bool fromHistory;
  final String category;
  final double quantity;
  final String unit;
  final StorageLocation location;
  final int? days;

  static _Guess? of(String name, QuickAddStore? quickAdd) {
    if (name.trim().isEmpty) return null;
    final t = quickAdd?.find(name);
    if (t != null) {
      return _Guess(
        key: 'history:${QuickAddStore.keyOf(t.name)}:${t.category}:${t.quantity}:${t.unit}:${t.location.name}:${t.expiryDays}',
        fromHistory: true,
        category: t.category,
        quantity: t.quantity,
        unit: t.unit,
        location: t.location,
        days: t.expiryDays,
      );
    }
    final g = FoodGuide.lookup(name);
    if (g == null) return null;
    return _Guess(
      key: 'guide:${g.name}',
      fromHistory: false,
      category: g.category,
      quantity: 1,
      unit: g.unit,
      location: g.location,
      days: g.days,
    );
  }

  String get summary => [
        Category.of(category).label,
        '${formatQuantity(quantity)}$unit',
        location.label,
        days == null ? '期限なし' : expiryDaysLabel(days!),
      ].join('・');

  @override
  bool operator ==(Object other) => other is _Guess && other.key == key;

  @override
  int get hashCode => key.hashCode;
}
