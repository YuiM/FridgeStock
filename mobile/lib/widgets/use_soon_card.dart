import 'package:material_ui/material_ui.dart';

import '../models/item.dart';
import '../models/meal_ideas.dart';
import '../theme.dart';
import 'item_tile.dart';

/// 期限が近い棚の下に添える献立のヒント1行（F-006）。押すと、期限が近い物の一覧と献立のヒントを出す。
/// 出せる献立がなければ何も出さない
class MealHintRow extends StatelessWidget {
  const MealHintRow({super.key, required this.stock, required this.today});

  /// 家族の在庫すべて
  final List<Item> stock;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final ideas = mealIdeas(stock, today);
    if (ideas.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('use-soon'),
      color: scheme.surface,
      child: InkWell(
        onTap: () => _showUseSoon(context, useSoonItems(stock, today), ideas, today),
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

void _showUseSoon(BuildContext context, List<Item> soon, List<MealIdea> ideas, DateTime today) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _UseSoonSheet(soon: soon, ideas: ideas, today: today),
  );
}

/// 「早めに使う」（F-006 段階1）。場所で絞り込んでいるあいだだけホームの上に出し、
/// ほかの場所にある期限の近い物も忘れないようにする（絞り込んでいなければ棚の札で分かる）。
/// 押すと、期限が近い物の一覧と献立のヒントを出す。期限が近い物がなければ何も出さない
class UseSoonCard extends StatelessWidget {
  const UseSoonCard({super.key, required this.stock, required this.today});

  /// 家族の在庫すべて（場所の絞り込みに関係なく）
  final List<Item> stock;
  final DateTime today;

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
        onTap: () => _showUseSoon(context, soon, ideas, today),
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

class _UseSoonSheet extends StatelessWidget {
  const _UseSoonSheet({required this.soon, required this.ideas, required this.today});

  final List<Item> soon;
  final List<MealIdea> ideas;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      key: const ValueKey('use-soon-sheet'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('早めに使う物', style: text.titleMedium),
          const SizedBox(height: 4),
          for (final i in soon)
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
          if (ideas.isEmpty)
            const Text('いまある材料で出せる献立のヒントはありません')
          else ...[
            for (final idea in ideas)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(idea.name, style: text.bodyLarge?.copyWith(fontWeight: FontWeight.bold)),
                    Text(
                      '家にある：${idea.uses.join('・')}'
                      '${idea.missing.isEmpty ? '' : '／あと必要：${idea.missing.join('・')}'}',
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Text(
              '主な材料だけを見ています（調味料・米は除く）。使う前に、食べられる状態か確かめてください。',
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }
}
