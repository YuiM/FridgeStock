import 'package:material_ui/material_ui.dart';

import '../models/item.dart';
import '../theme.dart';

Color expiryColor(ExpiryStatus status, BuildContext context) => switch (status) {
      ExpiryStatus.expired => ShelfColors.of(context).expired,
      ExpiryStatus.soon => ShelfColors.of(context).soon,
      ExpiryStatus.ok => Theme.of(context).colorScheme.primary,
      ExpiryStatus.none => Theme.of(context).colorScheme.onSurfaceVariant,
    };

/// 文字がこの倍率より大きいときは、ボタンを名前の下に移す（F-039：名前・数量・期限を切らない）
const stackedTextScale = 1.3;

bool isStackedText(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) / 16 > stackedTextScale;

/// 一覧の1行。期限は棚の札（ExpiryShelf）が言うので、ここでは日数だけを添える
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

  /// null なら押せない（数量が古いかもしれないとき。[onConsume]・[onDiscard] も同じ。F-050）
  final VoidCallback? onTap;
  final VoidCallback? onConsume;

  /// 「捨てた」（F-004）。期限切れの物だけ行に出す（ほかは編集画面から）
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: InkWell(
        onTap: onTap,
        child: _RowBody(item: item, today: today, onConsume: onConsume, onDiscard: onDiscard),
      ),
    );
  }
}

class _RowBody extends StatelessWidget {
  const _RowBody({required this.item, required this.today, required this.onConsume, required this.onDiscard});

  final Item item;
  final DateTime today;
  final VoidCallback? onConsume;
  final VoidCallback? onDiscard;

  /// 「あと3日　1パック　野菜室」。今日までと期限なしは札と同じになるので言わない
  String get _meta {
    final days = item.daysLeft(today);
    return [
      if (days != null && days != 0) item.expiryLabel(today),
      item.quantityLabel,
      item.location.label,
    ].join('　');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final expired = item.status(today) == ExpiryStatus.expired;
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(item.name, style: const TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.bold)),
        Text(_meta, style: TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurfaceVariant)),
      ],
    );
    final buttons = [
      if (expired)
        _RowButton(
          key: ValueKey('discard-${item.id}'),
          label: '捨てた',
          itemName: item.name,
          color: ShelfColors.of(context).expired,
          onPressed: onDiscard,
        ),
      _RowButton(
        key: ValueKey('consume-${item.id}'),
        label: '使った',
        itemName: item.name,
        color: scheme.primary,
        onPressed: onConsume,
      ),
    ];
    final stacked = isStackedText(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: stacked ? 14 : 8),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                info,
                const SizedBox(height: 10),
                Wrap(spacing: 10, runSpacing: 10, children: buttons),
              ],
            )
          : Row(
              children: [
                Expanded(child: info),
                for (final b in buttons) ...[const SizedBox(width: 8), b],
              ],
            ),
    );
  }
}

class _RowButton extends StatelessWidget {
  const _RowButton({
    super.key,
    required this.label,
    required this.itemName,
    required this.color,
    required this.onPressed,
  });

  final String label;
  final String itemName;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        side: BorderSide(color: onPressed == null ? ShelfColors.of(context).edge : color, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(72, 48),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
      ),
      onPressed: onPressed,
      // 読み上げでは、どの食材のボタンかも言う
      child: Text(label, semanticsLabel: '「$itemName」を$label'),
    );
  }
}

/// 使い切った・捨てた直後の行（F-035）。すぐ消すと下の行が指の下にずれてきて、
/// 二度触れたときに次の物を「使った」にしてしまうため、しばらく同じ場所・同じ高さで残す。押しても何も起きない
class GoneTile extends StatelessWidget {
  const GoneTile({super.key, required this.item, required this.today, required this.message});

  final Item item;
  final DateTime today;
  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 文字が大きいときは印を省き、名前に元の行と同じ幅を使う。ボタンの分の高さが空くので、名前も案内も切らずに入る
    final stacked = isStackedText(context);
    return ColoredBox(
      color: scheme.surface,
      child: Stack(
        children: [
          // 消える前と同じ行を見えない形で置き、高さをそろえる（文字の大きさや名前の長さが違っても）
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: _RowBody(item: item, today: today, onConsume: () {}, onDiscard: () {}),
          ),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (!stacked) ...[
                    Icon(Icons.check, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: TextStyle(
                            fontSize: 18,
                            height: 1.35,
                            color: scheme.onSurfaceVariant,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        Text(
                          message,
                          maxLines: stacked ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
