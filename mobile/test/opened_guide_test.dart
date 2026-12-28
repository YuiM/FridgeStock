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

  test('材料の名前が入っているだけの料理には出さない（どの品でも）', () {
    const dishes = [
      'ハンバーグ', 'タッカルビ', '鍋', 'チャーハン', 'スープ', 'グラタン', '炒め', '和え', 'サラダ', '煮', '焼き', 'カツ',
      '丼', 'パン', 'ピザ', 'トースト', 'サンド', 'ケーキ', 'プリン', 'ゼリー', 'アイス', 'カレー', 'うどん', '味', 'の唐揚げ',
    ];
    final wrong = [
      for (final g in FoodGuide.all.where((g) => openedDays.containsKey(g.name)))
        for (final n in g.names)
          for (final d in dishes)
            if (openedDaysFor('$n$d') != null) '$n$d',
    ];
    expect(wrong, isEmpty);
  });

  test('ほかの食材と組み合わせた名前に、4日以上の長い目安を出さない', () {
    const known = {'大根キムチ', '白菜キムチ', 'きゅうりキムチ'};
    final wrong = <String>[];
    for (final a in FoodGuide.all) {
      for (final an in a.names) {
        for (final b in FoodGuide.all.where((g) => openedDays.containsKey(g.name))) {
          for (final bn in b.names) {
            final days = openedDaysFor('$an$bn');
            if (days == null || days <= 3 || known.contains('$an$bn')) continue;
            // 「お漬物」のように、つなげた名前がたまたま同じ物になるときは別
            if (FoodGuide.all.any((g) => g.names.contains('$an$bn'))) continue;
            wrong.add('$an$bn $days');
          }
        }
      }
    }
    expect(wrong, isEmpty);
  });

  test('よくある名前', () {
    const cases = <String, int?>{
      'チーズ': 5, 'ベビーチーズ': 5, 'スライスチーズ 7枚入り': 5, 'モッツァレラチーズ': null, 'チーズハンバーグ': null,
      'キムチ': 7, '白菜キムチ': 7, '豚キムチ': null, 'キムチ鍋': null, 'キムチチャーハン': null,
      '牛乳 900ml': 2, '低脂肪牛乳': 2, 'ヨーグルト（無糖）': 3, 'ロースハム': 3, '絹豆腐': 1,
      '牛乳プリン': null, 'ハムサンド': null, 'ハムカツ': null, '豆腐ハンバーグ': null, 'ヨーグルトケーキ': null,
      'チーズ（モッツァレラ）': null, 'キムチ（豚）': null, 'キムチ（手作り）': null, 'キムチ(国産)': 7, 'チーズ（徳用）': 5,
      'お茶（ティーバッグ）': null, 'コーヒー（インスタント）': null, '牛乳（低温殺菌）': 2,
      '高野豆腐': null, 'スキムミルク': null, 'コーヒーゼリー': null,
    };
    for (final MapEntry(key: name, value: days) in cases.entries) {
      expect(openedDaysFor(name), days, reason: name);
    }
  });

  test('いくつ開けたかを聞くのは、1つずつ開ける物が2つ以上のときだけ', () {
    expect(canOpenOne(item('牛乳', quantity: 2)), isTrue);
    expect(canOpenOne(item('牛乳')), isFalse);
    expect(canOpenOne(item('牛乳', quantity: 2.5)), isFalse);
    expect(canOpenOne(item('ハム', quantity: 300, unit: 'g')), isFalse);
    expect(canOpenOne(item('スライスチーズ', quantity: 8, unit: '枚')), isFalse);
  });
}
