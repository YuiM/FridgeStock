import 'package:material_ui/material_ui.dart';

import '../models/item.dart';

Color expiryColor(ExpiryStatus status, ColorScheme scheme) => switch (status) {
      ExpiryStatus.expired => scheme.error,
      ExpiryStatus.soon => Colors.orange.shade800,
      ExpiryStatus.ok => scheme.primary,
      ExpiryStatus.none => scheme.outline,
    };

class ItemTile extends StatelessWidget {
  const ItemTile({
    super.key,
    required this.item,
    required this.today,
    required this.onTap,
    required this.onConsume,
    this.onDiscard,
  });

  final Item item;
  final DateTime today;
  final VoidCallback onTap;
  final VoidCallback onConsume;

  /// 「捨てた」（F-004）。期限切れの物だけ行に出す（ほかは編集画面から）
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final category = Category.of(item.category);
    final status = item.status(today);
    final color = expiryColor(status, scheme);

    return ListTile(
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: scheme.surfaceContainerHighest,
        child: Text(category.emoji, style: const TextStyle(fontSize: 20)),
      ),
      title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Row(
        children: [
          Icon(item.location.icon, size: 14, color: scheme.outline),
          const SizedBox(width: 4),
          // 幅が足りないときは場所の名前を切り、数量は必ず見せる（F-028：「野菜室・1…」と切れていた）
          Flexible(
            child: Text(
              item.location.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(' · ${item.quantityLabel}', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ExpiryBadge(label: item.expiryLabel(today), color: color, status: status),
          if (onDiscard != null && status == ExpiryStatus.expired)
            TextButton(
              key: ValueKey('discard-${item.id}'),
              style: TextButton.styleFrom(
                foregroundColor: scheme.error,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 48),
              ),
              onPressed: onDiscard,
              child: const Text('捨てた'),
            ),
          IconButton(
            tooltip: '使った',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: onConsume,
          ),
        ],
      ),
    );
  }
}

/// 使い切った・捨てた直後の行（F-035）。すぐ消すと下の行が指の下にずれてきて、
/// 二度触れたときに次の物を「使った」にしてしまうため、しばらく同じ場所・同じ高さで残す。押しても何も起きない
class GoneTile extends StatelessWidget {
  const GoneTile({super.key, required this.item, required this.message});

  final Item item;
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(Icons.check, color: color),
      ),
      title: Text(
        item.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, decoration: TextDecoration.lineThrough),
      ),
      subtitle: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color)),
    );
  }
}

class _ExpiryBadge extends StatelessWidget {
  const _ExpiryBadge({required this.label, required this.color, required this.status});

  final String label;
  final Color color;
  final ExpiryStatus status;

  @override
  Widget build(BuildContext context) {
    final filled = status == ExpiryStatus.expired || status == ExpiryStatus.soon;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? color.withValues(alpha: 0.12) : null,
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: filled ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }
}
