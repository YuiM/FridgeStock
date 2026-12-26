import '../models/food_guide.dart';
import '../models/item.dart';
import 'quick_add_store.dart';

/// まとめて追加（F-034 段階1）。買い物から帰ってきたときに、名前を並べて一度に登録する。
///
/// 「牛乳、卵 10個、豆腐」や改行・空白で区切った文を1品ずつに分け、それぞれ
/// 家族の「よく買う物」の前回の内容（あれば）→ 食材の辞書の目安（F-023）→ 何もなければ
/// 「その他・1個・冷蔵・期限なし」で中身を決める。数量（「卵 10個」「牛乳2本」「×2」）も読める。

/// 一度に追加できる品数の上限（貼り付けの間違いで何百件も入らないように）
const bulkAddLimit = 30;

/// まとめて追加の1品
class BulkEntry {
  const BulkEntry({required this.input, required this.source});

  final ItemInput input;
  final BulkSource source;

  String get name => input.name;

  /// 一覧に出す中身の説明（「乳製品・1本・冷蔵・1週間後」）
  String summary(DateTime today) {
    final expiry = input.expiryDate;
    final days = expiry == null
        ? null
        : DateTime.utc(expiry.year, expiry.month, expiry.day)
            .difference(DateTime.utc(today.year, today.month, today.day))
            .inDays;
    return [
      Category.of(input.category).label,
      '${formatQuantity(input.quantity)}${input.unit}',
      input.location.label,
      days == null ? '期限なし' : expiryDaysLabel(days),
    ].join('・');
  }
}

/// 中身をどこから決めたか
enum BulkSource {
  /// 家族の「よく買う物」の前回と同じ
  history,

  /// 食材の辞書の目安
  guide,

  /// 目安なし（その他・1個・冷蔵・期限なし）
  none,
}

/// 文を1品ずつに分ける（名前と、書いてあれば数量・単位）。
/// 区切りは改行・読点（、，,）・セミコロン・空白。数量だけの語（「10個」「×2」「3」）は前の名前に付け、
/// 単位だけの語（「ツナ 缶」の「缶」）は前の名前につなげる。
/// 名前に続けて書いた数量は、単位か「×」があるときだけ読む（「卵10個」「納豆×3」。
/// 「ヤクルト1000」のように数字で終わる名前はそのまま）。
List<({String name, double? quantity, String? unit})> parseBulkNames(String text) {
  final out = <({String name, double? quantity, String? unit})>[];
  for (final piece in text.split(RegExp(r'[\n\r、，,;；]+'))) {
    final tokens = piece.split(RegExp(r'[\s\u3000]+')).where((t) => t.isNotEmpty);
    var first = true; // 区切り（改行・読点）のあとの最初の語には、前の名前をつながない
    for (final raw in tokens) {
      final token = _halfWidthDigits(raw);
      final canAttach = !first && out.isNotEmpty && out.last.quantity == null;
      first = false;
      if (_quantityOnly.firstMatch(token) case final qty?) {
        if (canAttach) {
          final last = out.removeLast();
          out.add((name: last.name, quantity: double.parse(qty.group(1)!), unit: _unitOrNull(qty.group(2))));
        }
        continue; // 前に名前がない数量だけの語は捨てる
      }
      if (canAttach && _units.contains(token)) {
        final last = out.removeLast();
        out.add((name: '${last.name}$token', quantity: null, unit: null));
        continue;
      }
      if (_nameWithQuantity.firstMatch(token) case final m?) {
        final hasTimes = m.group(2) != null;
        out.add((
          name: m.group(1)!,
          quantity: double.parse(hasTimes ? m.group(2)! : m.group(4)!),
          unit: _unitOrNull(hasTimes ? m.group(3) : m.group(5)),
        ));
      } else {
        out.add((name: token, quantity: null, unit: null));
      }
    }
  }
  return out;
}

/// 文から追加する品を決める。同じ物（表記ゆれも同じとみなす）が同じ単位で2回出たら1品にまとめ、
/// 2回目に数量が書いてあれば足す。単位が違えば別の品にする（「牛乳、牛乳 1L」）。
/// [bulkAddLimit] を超えた分は入れない。
List<BulkEntry> planBulkAdd(String text, QuickAddStore? quickAdd, DateTime today) =>
    _plan(text, quickAdd, today, bulkAddLimit);

List<BulkEntry> _plan(String text, QuickAddStore? quickAdd, DateTime today, int? limit) {
  final t = DateTime(today.year, today.month, today.day);
  final entries = <BulkEntry>[];
  final indexByKey = <String, int>{};
  for (final p in parseBulkNames(text)) {
    final name = p.name.trim();
    final food = _sameFoodKey(name);
    if (food.isEmpty) continue;
    final entry = _entryFor(name, p.quantity, p.unit, quickAdd, t);
    final key = '$food|${entry.input.unit}';
    final at = indexByKey[key];
    if (at != null) {
      // 2回目に数量が書いてあれば足す（「卵、卵 4個」→ 5個）。書いていなければ同じ物の書き直しとみなす
      if (p.quantity != null) {
        final prev = entries[at];
        entries[at] = BulkEntry(
          input: _withQuantity(prev.input, prev.input.quantity + entry.input.quantity),
          source: prev.source,
        );
      }
      continue;
    }
    if (limit != null && entries.length >= limit) break;
    indexByKey[key] = entries.length;
    entries.add(entry);
  }
  return entries;
}

/// 文に入っている品数が上限を超えているか（画面で知らせる）
bool bulkOverLimit(String text, QuickAddStore? quickAdd, DateTime today) =>
    _plan(text, quickAdd, today, null).length > bulkAddLimit;

BulkEntry _entryFor(String name, double? quantity, String? unit, QuickAddStore? quickAdd, DateTime today) {
  final h = quickAdd?.find(name);
  if (h != null) {
    final base = h.toInput(today);
    return BulkEntry(
      input: ItemInput(
        name: h.name,
        category: base.category,
        quantity: quantity ?? base.quantity,
        unit: unit ?? base.unit,
        location: base.location,
        expiryDate: base.expiryDate,
      ),
      source: BulkSource.history,
    );
  }
  final g = FoodGuide.estimate(name);
  if (g != null) {
    return BulkEntry(
      input: ItemInput(
        name: name,
        category: g.category,
        quantity: quantity ?? 1,
        unit: unit ?? g.unit,
        location: g.location,
        expiryDate: g.days == null ? null : today.add(Duration(days: g.days!)),
      ),
      source: BulkSource.guide,
    );
  }
  return BulkEntry(
    input: ItemInput(
      name: name,
      category: 'other',
      quantity: quantity ?? 1,
      unit: unit ?? '個',
      location: StorageLocation.fridge,
    ),
    source: BulkSource.none,
  );
}

/// 同じ物とみなす鍵。表記ゆれをそろえ、辞書の名前・読みそのものなら同じ食材（「卵」と「たまご」）
String _sameFoodKey(String name) {
  final k = normalizeFoodName(name);
  if (k.isEmpty) return k;
  final g = FoodGuide.lookup(name);
  if (g != null && g.names.map(normalizeFoodName).contains(k)) return 'guide:${g.name}';
  return k;
}

/// 入らなかった物を欄に戻すときの1行（数量と単位も残す。もう一度読むと同じ品になる）。
/// 単位が読める単位でなければ「×数量」にする（単位は前回と同じ・目安から入り直す）
String bulkLineFor(ItemInput i) {
  final q = formatQuantity(i.quantity);
  return _units.contains(i.unit) ? '${i.name} $q${i.unit}' : '${i.name} ×$q';
}

ItemInput _withQuantity(ItemInput i, double quantity) => ItemInput(
      name: i.name,
      category: i.category,
      quantity: quantity,
      unit: i.unit,
      location: i.location,
      expiryDate: i.expiryDate,
      note: i.note,
    );

/// 数量のうしろに書ける単位（名前に続けて書いたときも、これだけを単位として読む）
const _units = [
  '個', '本', 'パック', 'p', '袋', '枚', '玉', '箱', '束', '丁', '尾', '切れ', '切', '房', '株', '缶',
  '粒', '合', '匹', '杯', '瓶', '把', 'ケース', 'ネット', 'g', 'kg', 'ml', 'mL', 'l', 'L', 'cc',
];
final _unitPattern = (_units.toList()..sort((a, b) => b.length.compareTo(a.length))).map(RegExp.escape).join('|');

// 数量だけの語：「10個」「×2」「2」「300g」
final _quantityOnly = RegExp('^[x×✕*＊]?(\\d+(?:\\.\\d+)?)($_unitPattern)?\$');
// 名前のうしろに数量：「卵10個」「豚肉300g」は単位があるとき、「牛乳×2」は「×」があるとき（単位は任意）
final _nameWithQuantity = RegExp(
    '^(.*?[^\\d\\s.x×✕*＊])(?:[x×✕*＊](\\d+(?:\\.\\d+)?)($_unitPattern)?|(\\d+(?:\\.\\d+)?)($_unitPattern))\$');

String? _unitOrNull(String? u) => (u == null || u.isEmpty) ? null : u;

String _halfWidthDigits(String s) => String.fromCharCodes(s.runes.map(
      (c) => switch (c) {
        >= 0xFF10 && <= 0xFF19 => c - 0xFEE0, // ０-９
        0xFF0E => 0x2E, // ．
        _ => c,
      },
    ));
