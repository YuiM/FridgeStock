import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/inventory_store.dart';

Item _item({DateTime? expiry, double quantity = 1}) => Item(
      id: '1',
      name: '牛乳',
      category: 'dairy',
      quantity: quantity,
      unit: '本',
      location: StorageLocation.fridge,
      expiryDate: expiry,
    );

void main() {
  final today = DateTime(2026, 12, 1, 15, 30);

  test('fromJson で全項目を読み込む', () {
    final item = Item.fromJson({
      'id': 'abc',
      'name': '卵',
      'category': 'egg',
      'quantity': 6,
      'unit': '個',
      'location': 'freezer',
      'expiry_date': '2026-12-10',
      'note': null,
    });
    expect(item.quantity, 6.0);
    expect(item.location, StorageLocation.freezer);
    expect(item.expiryDate, DateTime(2026, 12, 10));
    expect(item.quantityLabel, '6個');
  });

  test('期限のラベルと状態', () {
    expect(_item().expiryLabel(today), '期限なし');
    expect(_item().status(today), ExpiryStatus.none);
    expect(_item(expiry: DateTime(2026, 11, 29)).expiryLabel(today), '2日超過');
    expect(_item(expiry: DateTime(2026, 11, 29)).status(today), ExpiryStatus.expired);
    expect(_item(expiry: DateTime(2026, 12, 1)).expiryLabel(today), '今日まで');
    expect(_item(expiry: DateTime(2026, 12, 2)).expiryLabel(today), '明日まで');
    expect(_item(expiry: DateTime(2026, 12, 4)).status(today), ExpiryStatus.soon);
    expect(_item(expiry: DateTime(2026, 12, 5)).expiryLabel(today), 'あと4日');
    expect(_item(expiry: DateTime(2026, 12, 5)).status(today), ExpiryStatus.ok);
  });

  test('ItemInput.toJson は期限なし・空メモを null で送る', () {
    final json = const ItemInput(
      name: 'キャベツ',
      category: 'vegetable',
      quantity: 0.5,
      unit: '玉',
      location: StorageLocation.vegetable,
      note: '  ',
    ).toJson();
    expect(json['location'], 'vegetable');
    expect(json.containsKey('expiry_date'), isTrue);
    expect(json['expiry_date'], isNull);
    expect(json['note'], isNull);
  });

  test('数量と日付の表示', () {
    expect(formatQuantity(1), '1');
    expect(formatQuantity(0.5), '0.5');
    expect(formatQuantity(1.25), '1.25');
    expect(formatDate(DateTime(2026, 1, 5)), '2026-01-05');
    expect(formatDateJa(DateTime(2026, 12, 10)), '2026/12/10(木)');
  });

  group('isSameStock（よく買う物を同じ在庫に足すか）', () {
    const item = Item(
      id: '1',
      name: '牛乳',
      category: 'dairy',
      quantity: 1,
      unit: '本',
      location: StorageLocation.fridge,
      expiryDate: null,
    );
    ItemInput input({
      String name = '牛乳',
      String unit = '本',
      StorageLocation loc = StorageLocation.fridge,
      DateTime? expiry,
    }) => ItemInput(
      name: name,
      category: 'dairy',
      quantity: 1,
      unit: unit,
      location: loc,
      expiryDate: expiry,
    );

    test('名前（前後の空白・大文字小文字）・単位・場所・期限が同じなら同じ在庫', () {
      expect(isSameStock(item, input(name: ' 牛乳 ')), isTrue);
      final withDate = Item(
        id: '2',
        name: 'Milk',
        category: 'dairy',
        quantity: 1,
        unit: '本',
        location: StorageLocation.fridge,
        expiryDate: DateTime(2026, 12, 16),
      );
      expect(
        isSameStock(
          withDate,
          input(name: 'milk', expiry: DateTime(2026, 12, 16, 9)),
        ),
        isTrue,
      );
    });

    test('どれかが違えば別の在庫', () {
      expect(isSameStock(item, input(unit: '個')), isFalse);
      expect(isSameStock(item, input(loc: StorageLocation.freezer)), isFalse);
      expect(isSameStock(item, input(expiry: DateTime(2026, 12, 16))), isFalse);
      expect(isSameStock(item, input(name: '低脂肪牛乳')), isFalse);
    });
  });

  group('DiscardSummary（F-004）', () {
    test('捨てていなければ表示しない', () {
      final d = DiscardSummary.fromJson({'days': 30, 'count': 0, 'top': []});
      expect(d.label, isNull);
    });
    test('回数とよく捨てる物を1行に', () {
      final d = DiscardSummary.fromJson({
        'days': 30,
        'count': 3,
        'top': [
          {'name': '牛乳', 'times': 2},
          {'name': '豆腐', 'times': 1},
        ],
      });
      expect(d.label, 'この30日で捨てた物：3回（牛乳 ×2・豆腐）');
    });
  });
}
