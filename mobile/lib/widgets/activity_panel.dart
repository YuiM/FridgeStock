import 'package:material_ui/material_ui.dart';

import '../models/activity.dart';
import '../models/item.dart' show DiscardSummary, formatDateJa;
import '../theme.dart';

/// 家族の画面の「この7日の記録」（F-024）。記録のあった日を、扉に貼った丸い磁石のように7つ並べる。
/// 札と棚は期限にだけ使う決まり（docs/design.md）なので、ここでは使わない
class ActivityPanel extends StatelessWidget {
  const ActivityPanel({super.key, required this.activity, this.discards});

  final Activity activity;

  /// この30日で捨てた物。読めなければ null
  final DiscardSummary? discards;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final a = activity;
    final monthly = discards?.label;
    const body = TextStyle(fontSize: 16, height: 1.5);
    final quiet = TextStyle(fontSize: 14, height: 1.5, color: scheme.onSurfaceVariant);
    return Container(
      key: const ValueKey('activity-panel'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: ShelfColors.of(context).edge, width: 5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              'この${a.days}日の記録',
              style: const TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 12),
          if (a.isEmpty)
            const Text('まだありません。食材を追加すると、その日に印が付きます。', style: body)
          else ...[
            _Days(activity: a),
            const SizedBox(height: 14),
            Text('追加した物：${a.added}品', style: body),
            Text('捨てた物：${a.discarded}回（その前の${a.days}日は${a.discardedBefore}回）', style: body),
          ],
          if (monthly != null) Text(monthly, key: const ValueKey('discard-summary'), style: body),
          if (!a.isEmpty) ...[
            const SizedBox(height: 8),
            Text('使い切った物の記録は残らないため、印の付かない日にも使っていることがあります。', style: quiet),
          ],
        ],
      ),
    );
  }
}

class _Days extends StatelessWidget {
  const _Days({required this.activity});

  final Activity activity;

  static const _weekdays = ['月', '火', '水', '木', '金', '土', '日'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final a = activity;
    final active = [for (final d in a.dates) if (a.activeDays.contains(d)) d];
    return Semantics(
      container: true,
      label: active.isEmpty ? '記録のある日はありません' : '記録のある日：${active.map(formatDateJa).join('、')}',
      excludeSemantics: true,
      child: Row(
        children: [
          for (final d in a.dates)
            Expanded(
              child: Column(
                children: [
                  // 文字を大きくしても「今日」が隣の日に重ならず、印の高さもそろうように
                  SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(14) * 1.5,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        d == a.today ? '今日' : _weekdays[d.weekday - 1],
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          fontWeight: d == a.today ? FontWeight.bold : null,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    key: ValueKey('${a.activeDays.contains(d) ? 'active' : 'quiet'}-${d.month}-${d.day}'),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: a.activeDays.contains(d) ? scheme.onSurface : null,
                      border: a.activeDays.contains(d)
                          ? null
                          : Border.all(color: scheme.onSurfaceVariant, width: 1.5),
                    ),
                    // 色だけで分からせない
                    child: a.activeDays.contains(d)
                        ? Icon(Icons.check, size: 18, color: scheme.surface)
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
