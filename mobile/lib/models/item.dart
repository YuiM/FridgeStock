import 'package:material_ui/material_ui.dart';

/// 保管場所
enum StorageLocation {
  fridge('冷蔵', Icons.kitchen),
  freezer('冷凍', Icons.ac_unit),
  vegetable('野菜室', Icons.eco),
  pantry('常温', Icons.inventory_2);

  const StorageLocation(this.label, this.icon);
  final String label;
  final IconData icon;

  static StorageLocation fromJson(String value) =>
      StorageLocation.values.firstWhere((l) => l.name == value,
          orElse: () => StorageLocation.fridge);
}

/// カテゴリ（キー, 表示名, 絵文字）
class Category {
  const Category(this.key, this.label, this.emoji);
  final String key;
  final String label;
  final String emoji;

  static const all = [
    Category('vegetable', '野菜', '🥬'),
    Category('fruit', '果物', '🍎'),
    Category('meat', '肉', '🥩'),
    Category('fish', '魚', '🐟'),
    Category('dairy', '乳製品', '🥛'),
    Category('egg', '卵', '🥚'),
    Category('drink', '飲み物', '🧃'),
    Category('seasoning', '調味料', '🧂'),
    Category('prepared', '惣菜・作り置き', '🍱'),
    Category('frozen', '冷凍食品', '🧊'),
    Category('other', 'その他', '📦'),
  ];

  static Category of(String key) =>
      all.firstWhere((c) => c.key == key, orElse: () => all.last);
}

/// 期限の状態
enum ExpiryStatus { expired, soon, ok, none }

class Item {
  const Item({
    required this.id,
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.location,
    this.expiryDate,
    this.note,
  });

  final String id;
  final String name;
  final String category;
  final double quantity;
  final String unit;
  final StorageLocation location;
  final DateTime? expiryDate;
  final String? note;

  factory Item.fromJson(Map<String, dynamic> json) => Item(
        id: json['id'] as String,
        name: json['name'] as String,
        category: json['category'] as String? ?? 'other',
        quantity: (json['quantity'] as num).toDouble(),
        unit: json['unit'] as String? ?? '',
        location: StorageLocation.fromJson(json['location'] as String),
        expiryDate: parseDate(json['expiry_date'] as String?),
        note: json['note'] as String?,
      );

  /// 今日から期限までの日数（期限切れは負数）。期限なしは null。
  int? daysLeft(DateTime today) {
    final e = expiryDate;
    if (e == null) return null;
    final t = DateTime(today.year, today.month, today.day);
    return DateTime.utc(e.year, e.month, e.day)
        .difference(DateTime.utc(t.year, t.month, t.day))
        .inDays;
  }

  ExpiryStatus status(DateTime today, {int soonDays = 3}) {
    final d = daysLeft(today);
    if (d == null) return ExpiryStatus.none;
    if (d < 0) return ExpiryStatus.expired;
    if (d <= soonDays) return ExpiryStatus.soon;
    return ExpiryStatus.ok;
  }

  String expiryLabel(DateTime today) {
    final d = daysLeft(today);
    if (d == null) return '期限なし';
    if (d < 0) return '${-d}日超過';
    if (d == 0) return '今日まで';
    if (d == 1) return '明日まで';
    return 'あと$d日';
  }

  String get quantityLabel => '${formatQuantity(quantity)}$unit';

  /// 中身を比べるための文字列（家族の変更を読み直したとき、変わったかどうかを見る。F-033）
  String get signature =>
      [id, name, category, quantity, unit, location.name, expiryDate?.toIso8601String(), note].join('\u0000');
}

/// 追加・更新時に送る内容
class ItemInput {
  const ItemInput({
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.location,
    this.expiryDate,
    this.note,
  });

  final String name;
  final String category;
  final double quantity;
  final String unit;
  final StorageLocation location;
  final DateTime? expiryDate;
  final String? note;

  /// null も明示的に送る（PATCH で期限・メモをクリアできるように）
  Map<String, dynamic> toJson() => {
        'name': name,
        'category': category,
        'quantity': quantity,
        'unit': unit,
        'location': location.name,
        'expiry_date': expiryDate == null ? null : formatDate(expiryDate!),
        'note': (note == null || note!.trim().isEmpty) ? null : note!.trim(),
      };
}

class InventorySummary {
  const InventorySummary({
    required this.total,
    required this.expired,
    required this.expiringSoon,
  });

  final int total;
  final int expired;
  final int expiringSoon;

  factory InventorySummary.fromJson(Map<String, dynamic> json) => InventorySummary(
        total: json['total'] as int,
        expired: json['expired'] as int,
        expiringSoon: json['expiring_soon'] as int,
      );
}

/// 捨てた物の名前ごとの集計
typedef DiscardedName = ({
  String name,
  int times,
  double? quantity,
  String unit,
  DateTime? lastDiscardedAt,
});

/// この N 日で捨てた物（F-004）
class DiscardSummary {
  const DiscardSummary({required this.days, required this.count, required this.top});

  final int days;

  /// 捨てた回数
  final int count;

  /// よく捨てる物（回数の多い順）。`quantity` は捨てた量の合計（単位がそろわないときは null）
  final List<DiscardedName> top;

  factory DiscardSummary.fromJson(Map<String, dynamic> json) => DiscardSummary(
        days: json['days'] as int,
        count: json['count'] as int,
        top: [
          for (final t in (json['top'] as List? ?? const []))
            (
              name: (t as Map<String, dynamic>)['name'] as String,
              times: t['times'] as int,
              // 古いサーバーは量を返さない
              quantity: (t['quantity'] as num?)?.toDouble(),
              unit: (t['unit'] as String?) ?? '',
              lastDiscardedAt: DateTime.tryParse((t['last_discarded_at'] as String?) ?? ''),
            ),
        ],
      );

  /// 中身を比べるための文字列（F-033）
  String get signature => [
        days,
        count,
        for (final t in top) '${t.name}/${t.times}/${t.quantity}/${t.unit}/${t.lastDiscardedAt?.toIso8601String()}',
      ].join('\u0000');

  /// 家族の画面に出す1行。捨てていなければ null
  String? get label {
    if (count == 0) return null;
    final names = top.map((t) => t.times > 1 ? '${t.name} ×${t.times}' : t.name).join('・');
    return 'この$days日で捨てた物：$count回${names.isEmpty ? '' : '（$names）'}';
  }
}

DateTime? parseDate(String? s) {
  if (s == null || s.isEmpty) return null;
  final p = s.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

String formatDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

const _weekdays = ['月', '火', '水', '木', '金', '土', '日'];

/// 例: 2026/12/10(木)
String formatDateJa(DateTime d) =>
    '${d.year}/${d.month}/${d.day}(${_weekdays[d.weekday - 1]})';

/// 1.0 → "1", 0.5 → "0.5"
String formatQuantity(double q) {
  if (q == q.roundToDouble()) return q.toInt().toString();
  return q.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}
