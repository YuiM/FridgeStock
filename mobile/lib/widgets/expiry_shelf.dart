import 'package:material_ui/material_ui.dart';

import '../models/item.dart';
import '../theme.dart';

/// 期限の棚（docs/design.md）。一覧を期限の近い順の棚に分け、期限は棚の札で一度だけ言う
enum ExpiryShelf {
  expired('期限切れ'),
  today('今日まで'),
  soon('3日以内'),
  ok('まだ大丈夫'),
  none('期限なし');

  const ExpiryShelf(this.label);
  final String label;

  static ExpiryShelf of(Item item, DateTime today) => switch (item.status(today)) {
        ExpiryStatus.expired => ExpiryShelf.expired,
        ExpiryStatus.soon => item.daysLeft(today) == 0 ? ExpiryShelf.today : ExpiryShelf.soon,
        ExpiryStatus.ok => ExpiryShelf.ok,
        ExpiryStatus.none => ExpiryShelf.none,
      };

  /// 早めに使う物の棚か（献立のヒントを添える）
  bool get useSoon => this == today || this == soon;
}

/// 棚の上に付く札
class ShelfTag extends StatelessWidget {
  const ShelfTag({super.key, required this.shelf});

  final ExpiryShelf shelf;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = ShelfColors.of(context);
    final (background, foreground) = switch (shelf) {
      ExpiryShelf.expired => (colors.expired, colors.onExpired),
      ExpiryShelf.today || ExpiryShelf.soon => (colors.soon, colors.onSoon),
      ExpiryShelf.ok => (scheme.primary, scheme.onPrimary),
      ExpiryShelf.none => (scheme.onSurfaceVariant, scheme.surface),
    };
    return ColoredBox(
      color: scheme.surface,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(left: 16),
          padding: const EdgeInsets.fromLTRB(12, 3, 12, 4),
          decoration: BoxDecoration(
            color: background,
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
          ),
          child: Semantics(
            header: true,
            child: Text(
              shelf.label,
              style: TextStyle(fontSize: 15, height: 1.4, fontWeight: FontWeight.bold, color: foreground),
            ),
          ),
        ),
      ),
    );
  }
}

/// 棚板。次の棚との間を空ける
class ShelfEdge extends StatelessWidget {
  const ShelfEdge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        height: 5,
        margin: const EdgeInsets.only(bottom: 10),
        color: ShelfColors.of(context).edge,
      );
}
