import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';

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
}
