import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/food_guide.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/models/opened_guide.dart';

void main() {
  final now = DateTime(2026, 12, 30, 23, 50);

  Item item(
    String name, {
    DateTime? expiry,
    double quantity = 1,
    String unit = '本',
    StorageLocation location = StorageLocation.fridge,
  }) =>
      Item(
        id: '1',
        name: name,
        category: 'other',
        quantity: quantity,
        unit: unit,
        location: location,
        expiryDate: expiry,
      );

  test('目安の名前は、すべて食材の辞書の表示名。買ってからの目安より長くしない', () {
    for (final MapEntry(key: name, value: days) in openedDays.entries) {
      final guide = FoodGuide.all.where((g) => g.name == name).single;
      expect(days, inInclusiveRange(1, 7), reason: name);
      expect(days, lessThanOrEqualTo(guide.days!), reason: name);
    }
  });

  test('開けた日から数える（年をまたいでも）', () {
    expect(openedExpiry(item('牛乳', expiry: DateTime(2027, 1, 8)), now), DateTime(2027, 1, 1));
    expect(openedExpiry(item('低脂肪牛乳'), now), DateTime(2027, 1, 1));
    expect(openedExpiry(item('ロースハム', expiry: DateTime(2027, 1, 20)), now), DateTime(2027, 1, 2));
  });

  test('期限を延ばさない：目安と同じ日・もっと早い・切れているなら変えない', () {
    for (final d in [DateTime(2027, 1, 1), DateTime(2026, 12, 31), DateTime(2026, 12, 1)]) {
      expect(openedExpiry(item('牛乳', expiry: d), now), isNull);
    }
  });

  test('冷凍庫の物・冷凍食品・目安のない物・乾いた物・数量0には出さない', () {
    expect(openedExpiry(item('牛乳', location: StorageLocation.freezer), now), isNull);
    for (final name in ['冷凍ベーコン', '卵', '醤油', 'マヨネーズ', '麻婆豆腐の素', '粉ミルク', 'コーヒー豆', 'インスタントコーヒー', '麦茶パック', 'お茶漬け', '紅茶ティーバッグ', 'チーズケーキ']) {
      expect(openedExpiry(item(name), now), isNull, reason: name);
    }
    expect(openedExpiry(item('牛乳', quantity: 0), now), isNull);
  });

  test('いくつ開けたかを聞くのは、1つずつ開ける物が2つ以上のときだけ', () {
    expect(canOpenOne(item('牛乳', quantity: 2)), isTrue);
    expect(canOpenOne(item('牛乳')), isFalse);
    expect(canOpenOne(item('牛乳', quantity: 2.5)), isFalse);
    expect(canOpenOne(item('ハム', quantity: 300, unit: 'g')), isFalse);
    expect(canOpenOne(item('スライスチーズ', quantity: 8, unit: '枚')), isFalse);
  });
}
