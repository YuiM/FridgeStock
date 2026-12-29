import 'item.dart' show parseDate;

/// この [days] 日の記録（F-024）。数えるのはサーバー（`backend/src/activity.rs`）
class Activity {
  const Activity({
    required this.days,
    required this.today,
    required this.activeDays,
    required this.added,
    required this.discarded,
    required this.discardedBefore,
  });

  final int days;

  /// 数えた最後の日
  final DateTime today;

  /// 記録が残っている日。使い切った物の日時は残らないので「少なくともこの日」
  final Set<DateTime> activeDays;

  /// 追加した物の数（同じ名前は1つ）
  final int added;

  /// 捨てた回数と、その前の同じ日数で捨てた回数
  final int discarded;
  final int discardedBefore;

  factory Activity.fromJson(Map<String, dynamic> json) => Activity(
        days: json['days'] as int,
        today: parseDate(json['today'] as String)!,
        activeDays: {for (final d in json['active_days'] as List) parseDate(d as String)!},
        added: json['added'] as int,
        discarded: json['discarded'] as int,
        discardedBefore: json['discarded_before'] as int,
      );

  /// 古い日から今日まで
  List<DateTime> get dates =>
      [for (var i = days - 1; i >= 0; i--) DateTime(today.year, today.month, today.day - i)];

  bool get isEmpty => activeDays.isEmpty && added == 0 && discarded == 0 && discardedBefore == 0;
}
