import '../models/food_guide.dart';
import '../models/item.dart';
import 'quick_add_store.dart';

/// 店で「家にある？」を確かめるための答え（F-030②）。
/// 検索した言葉に合う在庫を、場所の絞り込みに関係なく家族の在庫すべてから探す。
class StockCheck {
  const StockCheck({required this.query, required this.matches});

  final String query;

  /// 検索に合う在庫（すべての場所）。期限の近い順（期限なしは後ろ）
  final List<Item> matches;

  bool get inStock => matches.isNotEmpty;

  /// 例：「家にあります：牛乳 2件・計 3本・いちばん近い期限 2日超過」。
  /// 名前や単位がそろわないとき（「ぎゅう」で牛乳と牛肉）は合計を出さない
  String label(DateTime today) {
    if (matches.isEmpty) return '「${query.trim()}」は家にありません';
    final first = matches.first;
    final sameName = matches.every((i) => normalizeFoodName(i.name) == normalizeFoodName(first.name));
    final sameUnit = matches.every((i) => i.unit.trim() == first.unit.trim());
    final parts = <String>[];
    if (matches.length == 1) {
      parts.add('${first.name} ${first.quantityLabel}（${first.location.label}）');
    } else {
      final total = matches.fold<double>(0, (s, i) => s + i.quantity);
      parts.add(sameName ? '${first.name} ${matches.length}件' : '${matches.length}件');
      if (sameName && sameUnit) parts.add('計 ${formatQuantity(total)}${first.unit}');
    }
    if (first.expiryDate != null) {
      final nearest = first.expiryLabel(today);
      parts.add(matches.length == 1 || sameName ? 'いちばん近い期限 $nearest' : 'いちばん近い期限 $nearest（${first.name}）');
    }
    return '家にあります：${parts.join('・')}';
  }

  /// 場所で絞り込んでいて、ほかの場所にだけある件数（絞り込みなしなら 0）
  int hiddenBy(StorageLocation? filter) =>
      filter == null ? 0 : matches.where((i) => i.location != filter).length;
}

/// 検索した言葉に合う在庫を、期限の近い順に（場所の絞り込みは見ない）
StockCheck checkStock(String query, Iterable<Item> all) {
  final found = all.where((i) => FoodGuide.matchesQuery(i.name, query)).toList()
    ..sort(compareByExpiry);
  return StockCheck(query: query, matches: found);
}

/// 期限の近い順（期限なしは後ろ）
int compareByExpiry(Item a, Item b) {
  final ea = a.expiryDate, eb = b.expiryDate;
  if (ea == null && eb == null) return a.name.compareTo(b.name);
  if (ea == null) return 1;
  if (eb == null) return -1;
  // 同じ期限なら名前順（サーバーの一覧と同じ）。渡す順番で「早めに使う」の文が変わらないように（F-035）
  final byDate = ea.compareTo(eb);
  return byDate != 0 ? byDate : a.name.compareTo(b.name);
}

/// 家にないとき、家族の「よく買う物」の履歴から前回の内容を探す（店でそのまま「買った」を押せるように）。
/// 名前が同じ（表記ゆれ・辞書の読みも）物を先に、なければ検索に合う物のうち回数の多い物
QuickAddTemplate? historyFor(String query, Iterable<QuickAddTemplate> history) {
  final q = normalizeFoodName(query);
  if (q.isEmpty) return null;
  final guide = FoodGuide.lookup(query);
  final guideNames = guide?.names.map(normalizeFoodName).toSet() ?? const <String>{};
  QuickAddTemplate? best;
  var bestExact = false;
  for (final t in history) {
    final k = normalizeFoodName(t.name);
    final exact = k == q || (guideNames.contains(q) && guideNames.contains(k));
    if (!exact && !FoodGuide.matchesQuery(t.name, query)) continue;
    if (best == null ||
        (exact && !bestExact) ||
        (exact == bestExact &&
            (t.count > best.count || (t.count == best.count && t.lastUsed.isAfter(best.lastUsed))))) {
      best = t;
      bestExact = exact;
    }
  }
  return best;
}

/// 一言で「前回」を言う：「前回 10個（12/10）」
String lastBoughtLabel(QuickAddTemplate t) {
  final d = t.lastUsed.toLocal();
  return '前回 ${formatQuantity(t.quantity)}${t.unit}（${d.month}/${d.day}）';
}

/// ワンタップ・「買った」で入れたとき、家にある前の分（期限や場所が違う同じ物）を一言で（F-030①）。
/// 例：「家に前の分 牛乳 1本（2日超過）もあります」。なければ null
String? olderStockNote(List<Item> others, DateTime today) {
  if (others.isEmpty) return null;
  final sorted = [...others]..sort(compareByExpiry);
  final first = sorted.first;
  final expiry = first.expiryDate == null ? '' : '（${first.expiryLabel(today)}）';
  final more = sorted.length > 1 ? 'ほか${sorted.length - 1}件' : '';
  return '家に前の分 ${first.quantityLabel}$expiry$moreもあります';
}
