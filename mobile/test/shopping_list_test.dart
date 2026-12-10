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
}
