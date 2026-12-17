import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/screens/item_form_screen.dart' show partialDiscardChoices;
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

  group('sameFoodInStock（家にあります、F-029）', () {
    Item stock(String id, String name, {DateTime? expiry}) => Item(
          id: id,
          name: name,
          category: 'other',
          quantity: 1,
          unit: '個',
          location: StorageLocation.fridge,
          expiryDate: expiry,
        );
    final items = [
      stock('a', '卵', expiry: DateTime(2026, 12, 9)),
      stock('b', 'タマゴ', expiry: DateTime(2026, 12, 3)),
      stock('c', 'たまご'),
      stock('d', '低脂肪牛乳'),
      stock('e', ' ＭＩＬＫ '),
      stock('f', '卵焼き'),
    ];
    List<String> ids(String name) => sameFoodInStock(name, items).map((i) => i.id).toList();

    test('表記ゆれ・辞書の読みで同じ物を、期限の近い順（期限なしは後ろ）に返す', () {
      expect(ids('たまご'), ['b', 'a', 'c']);
      expect(ids('卵'), ['b', 'a', 'c']);
    });
    test('名前に含むだけの別の物（卵焼き・低脂肪牛乳）は同じ物にしない', () {
      expect(ids('牛乳'), isEmpty);
      expect(ids('卵焼き'), ['f']);
    });
    test('辞書にない名前は、表記ゆれをそろえた完全一致', () {
      expect(ids('milk'), ['e']);
    });
    test('空の名前では何も返さない', () {
      expect(ids('  '), isEmpty);
    });
  });

  group('partialDiscardChoices（一部だけ捨てる、F-004④）', () {
    test('2以上の整数なら 1〜(数量-1) を最大5つ', () {
      expect(partialDiscardChoices(10), [1, 2, 3, 4, 5]);
      expect(partialDiscardChoices(3), [1, 2]);
      expect(partialDiscardChoices(2), [1]);
    });
    test('1以下・小数は選ばせない（全部捨てる）', () {
      expect(partialDiscardChoices(1), isEmpty);
      expect(partialDiscardChoices(0.5), isEmpty);
      expect(partialDiscardChoices(2.5), isEmpty);
    });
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
