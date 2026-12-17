import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/quick_add_store.dart';
import 'package:fridgestock/state/shopping_list.dart';

QuickAddTemplate t(String name, {double quantity = 1, String unit = '個', int count = 1}) =>
    QuickAddTemplate(
      name: name,
      category: 'other',
      quantity: quantity,
      unit: unit,
      location: StorageLocation.fridge,
      count: count,
      lastUsed: DateTime(2026, 12, 1),
    );

int _seq = 0;
Item stock(String name, double quantity, {String unit = '個'}) => Item(
      id: '${++_seq}',
      name: name,
      category: 'other',
      quantity: quantity,
      unit: unit,
      location: StorageLocation.fridge,
    );

void main() {
  test('在庫がない物は「切らしている」、前回の半分未満は「残りわずか」', () {
    final list = buildShoppingList(
      [t('牛乳', unit: '本'), t('卵', quantity: 10), t('バター')],
      [stock('卵', 4), stock('バター', 1)],
    );
    expect(list.map((e) => (e.name, e.reason)), [
      ('牛乳', ShoppingReason.outOfStock),
      ('卵', ShoppingReason.low),
    ]);
    expect(list[1].remaining, 4);
    expect(list[1].detail, 'いま 4個（前回 10個）');
  });

  test('名前は大文字小文字と前後の空白を無視し、同じ名前の在庫は合計する', () {
    final list = buildShoppingList(
      [t('Milk', quantity: 4)],
      [stock(' milk ', 1), stock('MILK', 1)],
    );
    expect(list, isEmpty); // 合計 2 は 4 の半分未満ではない
  });

  test('単位が違う在庫があるときは比べず「ある」とみなす', () {
    final list = buildShoppingList([t('卵', quantity: 10)], [stock('卵', 1, unit: 'パック')]);
    expect(list, isEmpty);
  });

  test('よく買う順に並び、コピー用の文面を作る', () {
    final list = buildShoppingList(
      [t('A', count: 1), t('B', count: 5), t('C', quantity: 10, count: 9)],
      [stock('C', 2)],
    );
    expect(list.map((e) => e.name), ['B', 'A', 'C']);
    expect(shoppingListText(list), '買い物リスト\n・B\n・A\n・C（いま 2個）');
  });

  group('捨てた物から少なめの量を提案する（F-004）', () {
    DiscardedName d(String name, {int times = 1, double? quantity, String unit = '個', DateTime? at}) => (
          name: name,
          times: times,
          quantity: quantity,
          unit: unit,
          lastDiscardedAt: at ?? DateTime.utc(2026, 12, 10),
        );

    test('前回買ったあとに捨てた量を引く（卵 10個で4個捨てた → 6個）', () {
      final list = buildShoppingList(
        [t('卵', quantity: 10)],
        const [],
        discards: [d('たまご', quantity: 1), d(' 卵 ', quantity: 4)],
      );
      expect(list.single.suggestedQuantity, 6);
      expect(list.single.buyQuantity, 6);
      expect(list.single.lossNote, 'この30日で1回捨てました（4個）→ 6個で足りそう');
      expect(shoppingListText(list), '買い物リスト\n・卵（少なめに 6個）');
    });

    test('2回以上なら1回あたりの量で、整数は切り上げる', () {
      final list = buildShoppingList(
        [t('卵', quantity: 10)],
        [stock('卵', 2)],
        discards: [d('卵', times: 2, quantity: 7)],
      );
      expect(list.single.reason, ShoppingReason.low);
      expect(list.single.suggestedQuantity, 7); // 10 - 3.5 = 6.5 → 7
      expect(list.single.lossNote, 'この30日で2回捨てました（合計 7個）→ 7個で足りそう');
      expect(shoppingListText(list), '買い物リスト\n・卵（いま 2個・少なめに 7個）');
    });

    test('全部捨てた・単位が違う・量が分からないときは量を提案せず、一言だけ出す', () {
      for (final discard in [
        d('牛乳', quantity: 1, unit: '本'),
        d('牛乳', quantity: 500, unit: 'ml'),
        d('牛乳', unit: '本'),
      ]) {
        final list = buildShoppingList([t('牛乳', unit: '本')], const [], discards: [discard]);
        expect(list.single.suggestedQuantity, isNull);
        expect(list.single.buyQuantity, 1);
        expect(list.single.lossNote, endsWith('。小さいサイズがあればそちらを'));
      }
    });

    test('捨てたあとに買い直していれば、もう量は見直したので提案しない（減り続けない）', () {
      final list = buildShoppingList(
        [t('卵', quantity: 6)], // lastUsed は 2026-12-01
        const [],
        discards: [d('卵', quantity: 4, at: DateTime.utc(2026, 11, 28))],
      );
      expect(list.single.discarded, isNull);
      expect(list.single.suggestedQuantity, isNull);
      expect(list.single.lossNote, isNull);
      expect(shoppingListText(list), '買い物リスト\n・卵');
    });

    test('小数の量は 0.1 単位で切り上げる', () {
      final list = buildShoppingList(
        [t('ひき肉', quantity: 0.5, unit: 'kg')],
        const [],
        discards: [d('ひき肉', quantity: 0.25, unit: 'kg')],
      );
      expect(list.single.suggestedQuantity, closeTo(0.3, 1e-9));
    });
  });
}
