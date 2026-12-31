import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../models/food_guide.dart';
import '../models/item.dart';
import '../models/opened_guide.dart';
import '../models/used_amount.dart';
import '../state/inventory_store.dart';
import '../state/quick_add_store.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show expiryColor, isStackedText;
import '../widgets/quick_add_bar.dart';
import '../widgets/remeasure_on_fonts_load.dart';
import '../widgets/snack.dart';
import 'bulk_add_screen.dart';

/// 編集画面で「捨てた」を押したときに返す（捨てる処理と取り消しはホームが行う）
class DiscardRequest {
  const DiscardRequest([this.amount]);

  /// 捨てた量。null なら残り全部（F-004④ 一部だけ捨てる）
  final double? amount;
}

/// 編集画面で「開けた」を押したときに返す（期限を縮める処理と取り消しはホームが行う。F-043）
class OpenRequest {
  const OpenRequest({required this.onlyOne});

  /// 1つだけ開けた（残りの期限は変えない）。false なら全部
  final bool onlyOne;
}

/// 追加・編集画面。保存・削除に成功したらスナックバー用のメッセージを返して閉じる。
/// 「捨てた」を押したら [DiscardRequest]、「開けた」を押したら [OpenRequest] を返して閉じる。
class ItemFormScreen extends StatefulWidget {
  const ItemFormScreen({super.key, required this.store, this.item, this.quickAdd, this.initialName});

  final InventoryStore store;

  /// よく買う物の履歴。null なら候補を出さない
  final QuickAddStore? quickAdd;

  /// null なら新規追加
  final Item? item;

  /// 新規追加のとき、名前欄に最初から入れておく（検索で「家にありません」から開いたとき。F-030②）
  final String? initialName;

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

  /// 家族の在庫（追加のときだけ読む。F-029「家にあります」）。読めなければ null
  List<Item>? _stock;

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
    _name = TextEditingController(text: item?.name ?? widget.initialName?.trim() ?? '');
    _quantity = TextEditingController(text: formatQuantity(item?.quantity ?? 1));
    _unit = TextEditingController(text: item?.unit ?? '個');
    _note = TextEditingController(text: item?.note ?? '');
    _category = item?.category ?? 'other';
    _location = item?.location ?? StorageLocation.fridge;
    _expiry = item?.expiryDate;
    if (!_isEdit) {
      _name.addListener(_applyGuess);
      // 名前を入れて開いたときも目安を入れる（最初のフレームのあと：initState では setState できない）
      if (_name.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _applyGuess();
        });
      }
      _loadStock();
    }
  }

  /// 家族の在庫を読む（絞り込み・検索に関係なく全部）。読めなくても追加はできる
  Future<void> _loadStock() async {
    try {
      final items = await widget.store.api.fetchItems();
      if (mounted) setState(() => _stock = items);
    } on Exception {
      // 電波が弱いときなど。お知らせを出さないだけ
    }
  }

  /// 新しく買った物を登録するときに、家にある前の分を片付ける（F-029）。
  /// 期限切れ・傷んでいたら「捨てた」（食品ロスとして数える）、食べ終わっていたら「使い切った」
  Future<void> _settleOld(Item old, {required bool discarded}) async {
    setState(() => _saving = true);
    try {
      final DiscardOutcome? outcome;
      if (discarded) {
        outcome = await widget.store.discard(old);
      } else {
        outcome = null;
        await widget.store.finish(old);
      }
      if (!mounted) return;
      setState(() => _stock = [...?_stock?.where((i) => i.id != old.id)]);
      showAppSnack(
        context,
        discarded
            ? '前の「${old.name}」を捨てた物に記録しました（${old.quantityLabel}）'
            : '前の「${old.name}」を使い切りました',
        action: SnackBarAction(
          label: '取り消す',
          onPressed: () async {
            try {
              if (outcome != null) {
                await widget.store.undoDiscard(old, outcome);
              } else {
                await widget.store.undoConsume(old, null);
              }
              await _loadStock();
            } on ApiException catch (e) {
              _showError(e.message);
            }
          },
        ),
      );
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 編集画面の「捨てた」。数量が2以上なら、いくつ捨てたかを聞く（F-004④）
  Future<void> _askDiscard() async {
    final item = widget.item!;
    final choices = partialDiscardChoices(item.quantity);
    if (choices.isEmpty) {
      Navigator.of(context).pop(const DiscardRequest());
      return;
    }
    final amount = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${item.name}」をいくつ捨てましたか？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('いま ${item.quantityLabel}。残りは在庫に残ります。'),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in choices)
                  OutlinedButton(
                    key: ValueKey('discard-amount-${formatQuantity(a)}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                    onPressed: () => Navigator.pop(ctx, a),
                    child: Text('${formatQuantity(a)}${item.unit}'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('discard-amount-all'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(ctx, item.quantity),
              child: Text('全部（${item.quantityLabel}）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('キャンセル')),
        ],
      ),
    );
    if (amount == null || !mounted) return;
    Navigator.of(context).pop(DiscardRequest(amount >= item.quantity ? null : amount));
  }

  /// 編集画面を開いてから、まだ保存していない変更があるか
  bool get _edited {
    final item = widget.item!;
    return _name.text.trim() != item.name ||
        double.tryParse(_quantity.text) != double.parse(formatQuantity(item.quantity)) ||
        _unit.text.trim() != item.unit ||
        _note.text.trim() != (item.note ?? '').trim() ||
        _category != item.category ||
        _location != item.location ||
        _expiry != item.expiryDate;
  }

  /// 「開けた」（F-043）。2つ以上あれば、1つだけか全部かを聞く
  Future<void> _askOpen() async {
    final item = widget.item!;
    if (_edited) {
      _showError('変えたところがまだ保存されていません。先に「保存」を押してください');
      return;
    }
    if (!canOpenOne(item)) {
      Navigator.of(context).pop(const OpenRequest(onlyOne: false));
      return;
    }
    final onlyOne = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('「${item.name}」をいくつ開けましたか？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('開けた分だけ期限を縮めます。'),
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('open-one'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('1${item.unit}だけ'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const ValueKey('open-all'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('全部（${item.quantityLabel}）'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('キャンセル')),
        ],
      ),
    );
    if (onlyOne == null || !mounted) return;
    Navigator.of(context).pop(OpenRequest(onlyOne: onlyOne));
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
      // 7列の幅は決まっているので、2倍の字では「31」が「3」に見える。日付が読める大きさで止める（F-042）
      builder: (context, child) => Theme(
        // 見出しの「12月29日(火)」の曜日が切れないように、文字が大きいときは元の大きさを下げておく
        data: isStackedText(context)
            ? Theme.of(context).copyWith(
                datePickerTheme: const DatePickerThemeData(headerHeadlineStyle: TextStyle(fontSize: 22)),
              )
            : Theme.of(context),
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: child!),
      ),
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

  /// まとめて追加を開く。追加したらその結果を持って追加画面も閉じる（ホームで取り消せる）
  Future<void> _openBulkAdd() async {
    final result = await Navigator.of(context).push<BulkAddResult>(
      MaterialPageRoute(
        builder: (_) => BulkAddScreen(store: widget.store, quickAdd: widget.quickAdd),
      ),
    );
    if (result != null && mounted) Navigator.of(context).pop(result);
  }

  /// 名前のすぐ下の「追加」
  Widget _inlineAdd() => FilledButton.tonal(
        key: const ValueKey('guess-add'),
        onPressed: _saving ? null : _save,
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          minimumSize: const Size(64, 40),
        ),
        child: const Text('追加'),
      );

  Widget _bulkAddButton([String label = 'まとめて']) => TextButton.icon(
        key: const ValueKey('open-bulk-add'),
        onPressed: _saving ? null : _openBulkAdd,
        icon: const Icon(Icons.playlist_add),
        label: Text(label),
      );

  void _selectLocation(StorageLocation l) {
    _touch(_Field.location);
    setState(() => _location = l);
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    // 文字が大きいときは、題名が切れないように「まとめて」を下に移し、場所は折り返して並べる（F-042）
    final large = isStackedText(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? '食材を編集' : '食材を追加'),
        actions: [
          // 買い物から帰ってきたとき、名前を並べて一度に登録する（F-034）
          if (!_isEdit && !large) _bulkAddButton(),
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
          // 下の余白は、ホームから残っているお知らせ（取り消す）に「捨てた」が隠れないため（F-040）
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.textScalerOf(context).scale(72)),
          children: [
            if (!_isEdit && large) Align(alignment: AlignmentDirectional.centerStart, child: _bulkAddButton('まとめて追加')),
            if (!_isEdit && widget.quickAdd != null)
              QuickAddBar(store: widget.store, quickAdd: widget.quickAdd!, enabled: !_saving),
            if (_isEdit)
              if (openedExpiry(widget.item!, _today) case final until?)
                _OpenedRow(until: until, today: _today, onOpened: _saving ? null : _askOpen),
            TextFormField(
              controller: _name,
              // よく買う物があるときは、キーボードで候補を隠さない
              autofocus: !_isEdit && (widget.quickAdd?.suggestions().isEmpty ?? true),
              decoration: const InputDecoration(labelText: '名前', hintText: '例: 牛乳'),
              // 目安が入ったら、キーボードの「完了」でそのまま追加できる（下までスクロールしなくてよい）。
              // 目安がなければキーボードを閉じるだけにして、すぐ下の「追加」を見せる（F-044）
              textInputAction: _isEdit ? TextInputAction.next : TextInputAction.done,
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
                      RemeasureOnFontsLoad(child: ActionChip(
                        key: ValueKey('name-option-${o.name}'),
                        avatar: Text(Category.of(o.category).emoji),
                        label: Text(o.name),
                        visualDensity: VisualDensity.compact,
                        onPressed: _saving ? null : () => _pickName(o.name),
                      )),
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
                    _inlineAdd(),
                  ],
                ),
              )
            // 辞書にも履歴にもない名前でも、下までスクロールせずに追加できる（F-044）
            else if (!_isEdit && _name.text.trim().isNotEmpty)
              Padding(
                key: const ValueKey('no-guess-hint'),
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '目安はありません。いまの内容：${_quantity.text.trim()}${_unit.text.trim()}・${_location.label}・'
                        '${_expiry == null ? '期限なし' : formatDateJa(_expiry!)}',
                        style: textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _inlineAdd(),
                  ],
                ),
              ),
            if (!_isEdit && _stock != null)
              if (sameFoodInStock(_name.text, _stock!) case final same when same.isNotEmpty)
                _InStockNotice(
                  items: same,
                  today: _today,
                  enabled: !_saving,
                  onFinish: (i) => _settleOld(i, discarded: false),
                  onDiscard: (i) => _settleOld(i, discarded: true),
                ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              // 目安で値が変わったら作り直す（initialValue は最初の1回しか見ないため）
              key: ValueKey('category-$_category'),
              initialValue: _category,
              // 文字が大きいときに、いちばん長い「惣菜・作り置き」がはみ出さないように
              isExpanded: true,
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
                    // 名前の下の「いまの内容」も書き直す（F-044）
                    onChanged: (_) => setState(() => _touch(_Field.quantity)),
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
                    onChanged: (_) => setState(() => _touch(_Field.unit)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final u in _unitSuggestions)
                  RemeasureOnFontsLoad(child: ActionChip(
                    label: Text(u),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _touch(_Field.unit);
                      setState(() => _unit.text = u);
                    },
                  )),
              ],
            ),
            const SizedBox(height: 24),
            Text('保管場所', style: textTheme.labelLarge),
            const SizedBox(height: 8),
            // 4つを横に等分すると「野菜室」が切れる
            if (large)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final l in StorageLocation.values)
                    RemeasureOnFontsLoad(child: ChoiceChip(
                      key: ValueKey('location-${l.name}'),
                      label: Text(l.label),
                      selected: _location == l,
                      onSelected: (_) => _selectLocation(l),
                    )),
                ],
              )
            else
              SegmentedButton<StorageLocation>(
                showSelectedIcon: false,
                segments: [
                  for (final l in StorageLocation.values)
                    ButtonSegment(value: l, label: Text(l.label, softWrap: false)),
                ],
                selected: {_location},
                onSelectionChanged: (s) => _selectLocation(s.first),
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
                  RemeasureOnFontsLoad(child: ActionChip(
                    label: Text(label),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _touch(_Field.expiry);
                      setState(() => _expiry = _today.add(Duration(days: days)));
                    },
                  )),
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
                onPressed: _saving ? null : _askDiscard,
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

/// 「開けた」の行（F-043）。開けると、書いてある期限より早く傷む物だけに出す
class _OpenedRow extends StatelessWidget {
  const _OpenedRow({required this.until, required this.today, required this.onOpened});

  /// いま開けたときの、新しい期限
  final DateTime until;
  final DateTime today;
  final VoidCallback? onOpened;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = DateTime.utc(until.year, until.month, until.day)
        .difference(DateTime.utc(today.year, today.month, today.day))
        .inDays;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '開けたら ${until.month}/${until.day} まで',
          style: const TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.bold),
        ),
        Text(
          '開けた日から$days日が目安です',
          style: TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
    final button = OutlinedButton(
      key: const ValueKey('open-button'),
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        side: BorderSide(color: scheme.primary, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        minimumSize: const Size(88, 48),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
      onPressed: onOpened,
      child: const Text('開けた'),
    );
    final stacked = isStackedText(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 24),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: ShelfColors.of(context).edge, width: 5)),
      ),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [text, const SizedBox(height: 10), button],
            )
          : Row(children: [Expanded(child: text), const SizedBox(width: 12), button]),
    );
  }
}

enum _Field { category, quantity, unit, location, expiry }

/// 「家にあります」（F-029）。追加しようとしている物が家にあれば、期限の近い順に見せる。
/// 買ってきた物を登録するときに、前の分が残っているか・傷んでいないかに気づける。
/// 前の分を食べ終わっていた・捨てていたら、その場で片付けられる（在庫の記憶を正しく保つ）
class _InStockNotice extends StatelessWidget {
  const _InStockNotice({
    required this.items,
    required this.today,
    required this.enabled,
    required this.onFinish,
    required this.onDiscard,
  });

  final List<Item> items;
  final DateTime today;
  final bool enabled;
  final ValueChanged<Item> onFinish;
  final ValueChanged<Item> onDiscard;

  static const _shown = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final shown = items.take(_shown).toList();
    return Card(
      key: const ValueKey('in-stock'),
      margin: const EdgeInsets.only(top: 10),
      color: scheme.secondaryContainer.withValues(alpha: 0.5),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.home_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    items.length == 1 ? '家にあります' : '家にあります（${items.length}件）',
                    style: textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            for (final i in shown) _row(context, i),
            if (items.length > _shown)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: Text('ほか ${items.length - _shown}件', style: textTheme.bodySmall),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Text(
                '前の分を食べ終わっていたら「使い切った」、傷んでいたら「捨てた」で片付けられます',
                style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, Item i) {
    final scheme = Theme.of(context).colorScheme;
    final status = i.status(today);
    final color = status == ExpiryStatus.ok || status == ExpiryStatus.none
        ? scheme.onSurfaceVariant
        : expiryColor(status, context);
    return Padding(
      key: ValueKey('in-stock-${i.id}'),
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text.rich(
            TextSpan(children: [
              TextSpan(text: '${i.name} ${i.quantityLabel}・${i.location.label}・'),
              TextSpan(
                text: i.expiryLabel(today),
                style: TextStyle(
                  color: color,
                  fontWeight: status == ExpiryStatus.expired || status == ExpiryStatus.soon
                      ? FontWeight.bold
                      : null,
                ),
              ),
            ]),
          ),
          TextButton(
            key: ValueKey('in-stock-finish-${i.id}'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: enabled ? () => onFinish(i) : null,
            child: const Text('使い切った'),
          ),
          TextButton(
            key: ValueKey('in-stock-discard-${i.id}'),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 40),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
              foregroundColor: scheme.error,
            ),
            onPressed: enabled ? () => onDiscard(i) : null,
            child: const Text('捨てた'),
          ),
        ],
      ),
    );
  }
}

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
    final g = FoodGuide.estimate(name);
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
