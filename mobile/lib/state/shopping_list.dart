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
  });

  final QuickAddTemplate template;
  final ShoppingReason reason;

  /// いまの在庫の合計（[ShoppingReason.low] のとき）
  final double remaining;

  String get name => template.name;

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
List<ShoppingEntry> buildShoppingList(
  List<QuickAddTemplate> history,
  List<Item> stock,
) {
  final byName = <String, List<Item>>{};
  for (final item in stock) {
    byName.putIfAbsent(QuickAddStore.keyOf(item.name), () => []).add(item);
  }
  final out = <ShoppingEntry>[];
  final low = <ShoppingEntry>[];
  for (final t in history) {
    final items = byName[QuickAddStore.keyOf(t.name)] ?? const <Item>[];
    final remaining = items.fold<double>(0, (sum, i) => sum + i.quantity);
    if (items.isEmpty || remaining <= 0) {
      out.add(ShoppingEntry(template: t, reason: ShoppingReason.outOfStock));
      continue;
    }
    final sameUnit = items.every((i) => i.unit.trim() == t.unit.trim());
    if (sameUnit && remaining < t.quantity / 2) {
      low.add(ShoppingEntry(template: t, reason: ShoppingReason.low, remaining: remaining));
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

/// LINE などに貼る文面
String shoppingListText(List<ShoppingEntry> entries) {
  final lines = <String>['買い物リスト'];
  for (final e in entries) {
    lines.add(e.reason == ShoppingReason.low
        ? '・${e.name}（いま ${formatQuantity(e.remaining)}${e.template.unit}）'
        : '・${e.name}');
  }
  return lines.join('\n');
}
