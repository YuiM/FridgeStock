import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/item.dart';
import '../models/meal_ideas.dart';
import '../models/used_amount.dart';
import '../theme.dart';
import 'item_tile.dart';
import 'remeasure_on_fonts_load.dart';

/// 献立を作ったときに、使った物と量（減らさない物は入れない）を受け取る
typedef OnCooked = void Function(MealIdea idea, List<({Item item, double amount})> uses);

/// 期限が近い棚の下に添える献立のヒント1行（F-006）。押すと、期限が近い物の一覧と献立のヒントを出す。
/// 出せる献立がなければ何も出さない
class MealHintRow extends StatelessWidget {
  const MealHintRow({super.key, required this.stock, required this.today, required this.onCooked});

  /// 家族の在庫すべて
  final List<Item> stock;
  final DateTime today;

  /// null なら「作った」を出さない（数量が古いかもしれないとき。F-050）
  final OnCooked? onCooked;

  @override
  Widget build(BuildContext context) {
    final ideas = mealIdeas(stock, today);
    if (ideas.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('use-soon'),
      color: scheme.surface,
      child: InkWell(
        onTap: () => _showUseSoon(context, useSoonItems(stock, today), ideas, today, onCooked),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: ShelfColors.of(context).edge))),
          child: Text(
            '献立のヒント：${_ideaLabel(ideas.first)}',
            style: TextStyle(
              fontSize: 15,
              height: 1.4,
              fontWeight: FontWeight.bold,
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

String _ideaLabel(MealIdea idea) =>
    idea.missing.isEmpty ? idea.name : '${idea.name}（あと${idea.missing.join('・')}）';

void _showUseSoon(BuildContext context, List<Item> soon, List<MealIdea> ideas, DateTime today, OnCooked? onCooked) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _UseSoonSheet(soon: soon, ideas: ideas, today: today, onCooked: onCooked),
  );
}

/// 「早めに使う」（F-006 段階1）。場所で絞り込んでいるあいだだけホームの上に出し、
/// ほかの場所にある期限の近い物も忘れないようにする（絞り込んでいなければ棚の札で分かる）。
/// 押すと、期限が近い物の一覧と献立のヒントを出す。期限が近い物がなければ何も出さない
class UseSoonCard extends StatelessWidget {
  const UseSoonCard({super.key, required this.stock, required this.today, required this.onCooked});

  /// 家族の在庫すべて（場所の絞り込みに関係なく）
  final List<Item> stock;
  final DateTime today;

  /// null なら「作った」を出さない（数量が古いかもしれないとき。F-050）
  final OnCooked? onCooked;

  /// カードに名前を出す数。残りは「ほか2品」（3つだと 375px で3行になり、一覧が下に押される）
  static const _maxNames = 2;

  @override
  Widget build(BuildContext context) {
    final soon = useSoonItems(stock, today);
    if (soon.isEmpty) return const SizedBox.shrink();
    final ideas = mealIdeas(stock, today);
    final text = Theme.of(context).textTheme;
    final color = ShelfColors.of(context).soon;
    final names = soon.take(_maxNames).map((i) => '${i.name}（${i.expiryLabel(today)}）').join('・');
    final rest = soon.length - _maxNames;
    return Card(
      key: const ValueKey('use-soon'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showUseSoon(context, soon, ideas, today, onCooked),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              Icon(Icons.schedule, size: 20, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '早めに使う：$names${rest > 0 ? ' ほか$rest品' : ''}',
                      style: text.bodyMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    if (ideas.isNotEmpty)
                      Text('献立のヒント：${_ideaLabel(ideas.first)}', style: text.bodySmall),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _UseSoonSheet extends StatefulWidget {
  const _UseSoonSheet({required this.soon, required this.ideas, required this.today, required this.onCooked});

  final List<Item> soon;
  final List<MealIdea> ideas;
  final DateTime today;
  final OnCooked? onCooked;

  @override
  State<_UseSoonSheet> createState() => _UseSoonSheetState();
}

class _UseSoonSheetState extends State<_UseSoonSheet> {
  /// 使った量を選んでいる献立。null なら一覧を出す
  MealIdea? _cooking;

  /// 在庫の id → 使った量
  final _amounts = <String, double>{};

  /// 中身を入れ替えても縮まないように、一覧のときの高さを残す
  /// （二度触れたときに、縮んでできた外側に当たって閉じないように）
  double _minHeight = 0;

  /// 入れ替えた直後は押しても何も起きない（「作った」の二度押しが、同じ場所に出たボタンに当たらないように）
  Timer? _settling;

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }

  void _show(MealIdea? idea) {
    _settling?.cancel();
    setState(() {
      _minHeight = context.size?.height ?? 0;
      _cooking = idea;
      _amounts
        ..clear()
        ..addAll({for (final i in idea?.items ?? const <Item>[]) i.id: initialUsed(i)});
      _settling = Timer(const Duration(milliseconds: 500), () => setState(() => _settling = null));
    });
  }

  void _record(MealIdea idea) {
    final uses = [
      for (final i in idea.items)
        if (_amounts[i.id]! > 0) (item: i, amount: _amounts[i.id]!),
    ];
    Navigator.of(context).pop();
    widget.onCooked?.call(idea, uses);
  }

  @override
  Widget build(BuildContext context) {
    final idea = _cooking;
    return AbsorbPointer(
      absorbing: _settling != null,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: _minHeight),
        child: SingleChildScrollView(
          // 入れ替えたら上から見せる
          key: ValueKey(idea == null ? 'use-soon-sheet' : 'cook-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: idea == null ? _buildIdeas(context) : _buildCooking(context, idea),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildIdeas(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final today = widget.today;
    return [
      Text('早めに使う物', style: text.titleMedium),
      const SizedBox(height: 4),
      for (final i in widget.soon)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Expanded(child: Text('${i.name}　${i.quantityLabel}・${i.location.label}')),
              const SizedBox(width: 8),
              Text(
                i.expiryLabel(today),
                style: TextStyle(color: expiryColor(i.status(today), context), fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      const Divider(height: 24),
      Text('献立のヒント', style: text.titleMedium),
      const SizedBox(height: 4),
      if (widget.ideas.isEmpty)
        const Text('いまある材料で出せる献立のヒントはありません')
      else ...[
        for (final idea in widget.ideas) _buildIdea(context, idea),
        const SizedBox(height: 4),
        Text(
          '主な材料だけを見ています（調味料・米は除く）。使う前に、食べられる状態か確かめてください。',
          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
      const SizedBox(height: 12),
      FilledButton.tonal(
        style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('閉じる'),
      ),
    ];
  }

  Widget _buildIdea(BuildContext context, MealIdea idea) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(idea.name, style: text.bodyLarge?.copyWith(fontWeight: FontWeight.bold)),
        Text(
          '家にある：${idea.uses.join('・')}'
          '${idea.missing.isEmpty ? '' : '／あと必要：${idea.missing.join('・')}'}',
          style: text.bodySmall,
        ),
      ],
    );
    final button = widget.onCooked == null
        ? null
        : OutlinedButton(
            key: ValueKey('cooked-${idea.name}'),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.primary,
              side: BorderSide(color: scheme.primary, width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(72, 48),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            onPressed: () => _show(idea),
            child: Text('作った', semanticsLabel: '「${idea.name}」を作った'),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: isStackedText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, if (button != null) ...[const SizedBox(height: 8), button]],
            )
          : Row(children: [Expanded(child: info), if (button != null) ...[const SizedBox(width: 8), button]]),
    );
  }

  List<Widget> _buildCooking(BuildContext context, MealIdea idea) {
    final scheme = Theme.of(context).colorScheme;
    final count = _amounts.values.where((a) => a > 0).length;
    return [
      Semantics(
        header: true,
        child: Text(
          '${idea.name}に使った量',
          style: const TextStyle(fontSize: 20, height: 1.4, fontWeight: FontWeight.bold),
        ),
      ),
      for (final i in idea.items) _buildUsed(context, i),
      const SizedBox(height: 16),
      FilledButton(
        key: const ValueKey('cook-record'),
        style: FilledButton.styleFrom(
          minimumSize: const Size(72, 52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        onPressed: count == 0 ? null : () => _record(idea),
        child: Text(count == 0 ? '使った物を選んでください' : '$count品を減らす'),
      ),
      const SizedBox(height: 4),
      TextButton(
        style: TextButton.styleFrom(minimumSize: const Size(72, 48), foregroundColor: scheme.primary),
        onPressed: () => _show(null),
        child: const Text('献立のヒントに戻る'),
      ),
    ];
  }

  /// 材料1つ：名前、減らしたあとの数量、使った量の選択肢
  Widget _buildUsed(BuildContext context, Item item) {
    final scheme = Theme.of(context).colorScheme;
    final amount = _amounts[item.id]!;
    final left = item.quantity - amount;
    final after = left <= 0 ? 'なし' : '${formatQuantity(left)}${item.unit}';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: ShelfColors.of(context).edge))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.name, style: const TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.bold)),
          Text(
            amount == 0 ? '${item.quantityLabel}のまま' : '${item.quantityLabel} → $after',
            key: ValueKey('cook-after-${item.id}'),
            semanticsLabel: amount == 0 ? '${item.quantityLabel}のまま' : '${item.quantityLabel}から$afterへ',
            style: amount == 0
                ? TextStyle(fontSize: 16, height: 1.5, color: scheme.onSurfaceVariant)
                : TextStyle(fontSize: 16, height: 1.5, fontWeight: FontWeight.bold, color: scheme.onSurface),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final c in usedChoices(item))
                RemeasureOnFontsLoad(
                  child: ChoiceChip(
                    key: ValueKey('cook-${item.id}-${c.label}'),
                    label: Text(c.label, semanticsLabel: '「${item.name}」${c.label}'),
                    selected: amount == c.amount,
                    showCheckmark: false,
                    // 濡れた手・ちらっと見ただけでも、選んだ量が分かる濃さにする
                    selectedColor: scheme.primary,
                    labelStyle: TextStyle(
                      fontSize: 16,
                      fontWeight: amount == c.amount ? FontWeight.bold : FontWeight.normal,
                      color: amount == c.amount ? scheme.onPrimary : scheme.onSurface,
                    ),
                    onSelected: (_) => setState(() => _amounts[item.id] = c.amount),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
