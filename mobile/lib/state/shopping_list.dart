import '../models/item.dart';
import 'quick_add_store.dart';

/// 買い物リストの1行の種類
enum ShoppingReason {
  /// 家に1つもない
  outOfStock,

  /// 残りが前回買った量の半分より少ない
  low,
}

/// 買い物リストの1行（「よく買う物」の履歴と、いまの在庫から作る）
class ShoppingEntry {
  const ShoppingEntry({
    required this.template,
    required this.reason,
    this.remaining = 0,
    this.discarded,
    this.suggestedQuantity,
  });

  final QuickAddTemplate template;
  final ShoppingReason reason;

  /// いまの在庫の合計（[ShoppingReason.low] のとき）
  final double remaining;

  /// 前回買ったあとに捨てた記録（この30日。F-004）。捨てていなければ null
  final DiscardedName? discarded;

  /// 捨てた分を引いた「これで足りそうな量」。少なくできないときは null
  final double? suggestedQuantity;

  String get name => template.name;

  /// 「買った」で在庫に入れる量（少なめの提案があればそれ）
  double get buyQuantity => suggestedQuantity ?? template.quantity;

  /// 捨てた物の一言（例：「この30日で1回捨てました（4個）→ 6個で足りそう」）。捨てていなければ null
  String? get lossNote {
    final d = discarded;
    if (d == null) return null;
    final unit = template.unit;
    final amount = d.quantity != null && _sameUnit(d.unit, unit)
        ? '（${d.times > 1 ? '合計 ' : ''}${formatQuantity(d.quantity!)}$unit）'
        : '';
    final head = 'この30日で${d.times}回捨てました$amount';
    final s = suggestedQuantity;
    if (s == null) return '$head。小さいサイズがあればそちらを';
    // 「（4個）→ 6個」のように、かっこの後ろには空白を入れない
    return '$head${amount.isEmpty ? ' → ' : '→ '}${formatQuantity(s)}$unitで足りそう';
  }

  /// 一覧とコピーで使う補足（例：「いま 2個（前回 10個）」）
  String get detail => switch (reason) {
        ShoppingReason.outOfStock =>
          '前回 ${formatQuantity(template.quantity)}${template.unit}・${template.location.label}',
        ShoppingReason.low =>
          'いま ${formatQuantity(remaining)}${template.unit}（前回 ${formatQuantity(template.quantity)}${template.unit}）',
      };
}

/// よく買う物の履歴のうち、切らしている物・残りわずかな物を並べる。
///
/// - 同じ名前（大文字小文字・前後の空白は無視）の在庫が1つもなければ「切らしている」
/// - 在庫の単位がすべて履歴と同じで、合計が前回買った量の半分より少なければ「残りわずか」
///   （単位が違う在庫が混ざるときは比べられないので「ある」とみなす）
/// - 切らしている物 → 残りわずかな物の順。それぞれ、よく買う順
/// - [discards]（この30日で捨てた物）のうち、**前回買ったあとに捨てた**物は、捨てた量（1回あたり）を
///   前回の量から引いた「少なめの量」を提案する（F-004）。前回買ったのが捨てたより後なら、
///   もう量を見直したあとなので提案しない（毎回少しずつ減り続けないように）
List<ShoppingEntry> buildShoppingList(
  List<QuickAddTemplate> history,
  List<Item> stock, {
  List<DiscardedName> discards = const [],
}) {
  final discardByName = <String, DiscardedName>{
    for (final d in discards) QuickAddStore.keyOf(d.name): d,
  };
  final byName = <String, List<Item>>{};
  for (final item in stock) {
    byName.putIfAbsent(QuickAddStore.keyOf(item.name), () => []).add(item);
  }
  final out = <ShoppingEntry>[];
  final low = <ShoppingEntry>[];
  for (final t in history) {
    final items = byName[QuickAddStore.keyOf(t.name)] ?? const <Item>[];
    final remaining = items.fold<double>(0, (sum, i) => sum + i.quantity);
    final d = discardByName[QuickAddStore.keyOf(t.name)];
    final discarded = d != null && (d.lastDiscardedAt == null || d.lastDiscardedAt!.isAfter(t.lastUsed)) ? d : null;
    final suggested = discarded == null ? null : suggestQuantity(t, discarded);
    if (items.isEmpty || remaining <= 0) {
      out.add(ShoppingEntry(
        template: t,
        reason: ShoppingReason.outOfStock,
        discarded: discarded,
        suggestedQuantity: suggested,
      ));
      continue;
    }
    final sameUnit = items.every((i) => _sameUnit(i.unit, t.unit));
    if (sameUnit && remaining < t.quantity / 2) {
      low.add(ShoppingEntry(
        template: t,
        reason: ShoppingReason.low,
        remaining: remaining,
        discarded: discarded,
        suggestedQuantity: suggested,
      ));
    }
  }
  int byFrequency(ShoppingEntry a, ShoppingEntry b) {
    final c = b.template.count.compareTo(a.template.count);
    return c != 0 ? c : b.template.lastUsed.compareTo(a.template.lastUsed);
  }

  out.sort(byFrequency);
  low.sort(byFrequency);
  return [...out, ...low];
}

bool _sameUnit(String a, String b) => a.trim() == b.trim();

/// 前回の量 − 捨てた量（1回あたり）。整数の量なら切り上げる。
/// 単位が違う・量が分からない・0 以下になる・減らないときは null（量では提案しない）
double? suggestQuantity(QuickAddTemplate t, DiscardedName d) {
  final q = d.quantity;
  if (q == null || d.times <= 0 || !_sameUnit(d.unit, t.unit)) return null;
  final raw = t.quantity - q / d.times;
  final whole = t.quantity == t.quantity.roundToDouble();
  final s = whole ? raw.ceilToDouble() : (raw * 10).ceilToDouble() / 10;
  if (s <= 0 || s >= t.quantity) return null;
  return s;
}

/// LINE などに貼る文面
String shoppingListText(List<ShoppingEntry> entries) {
  final lines = <String>['買い物リスト'];
  for (final e in entries) {
    final notes = [
      if (e.reason == ShoppingReason.low) 'いま ${formatQuantity(e.remaining)}${e.template.unit}',
      if (e.suggestedQuantity != null) '少なめに ${formatQuantity(e.suggestedQuantity!)}${e.template.unit}',
    ];
    lines.add(notes.isEmpty ? '・${e.name}' : '・${e.name}（${notes.join('・')}）');
  }
  return lines.join('\n');
}
