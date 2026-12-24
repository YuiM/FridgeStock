import 'package:material_ui/material_ui.dart';

import '../models/item.dart';
import '../models/meal_ideas.dart';
import 'item_tile.dart';

/// ホームの上に出す「早めに使う」（F-006 段階1）。期限が近い物の名前と、献立のヒントを1つ。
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
    final color = Colors.orange.shade800;
    final names = soon.take(_maxNames).map((i) => '${i.name}（${i.expiryLabel(today)}）').join('・');
    final rest = soon.length - _maxNames;
    return Card(
      key: const ValueKey('use-soon'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(context, soon, ideas),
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

  static String _ideaLabel(MealIdea idea) =>
      idea.missing.isEmpty ? idea.name : '${idea.name}（あと${idea.missing.join('・')}）';

  void _showDetails(BuildContext context, List<Item> soon, List<MealIdea> ideas) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _UseSoonSheet(soon: soon, ideas: ideas, today: today),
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
                    style: TextStyle(color: expiryColor(i.status(today), scheme), fontWeight: FontWeight.bold),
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
              style: text.bodySmall?.copyWith(color: scheme.outline),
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
