import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/models/meal_ideas.dart';
import 'package:fridgestock/models/used_amount.dart';

Item item(String name, double quantity, String unit) => Item(
      id: '1',
      name: name,
      category: 'other',
      quantity: quantity,
      unit: unit,
      location: StorageLocation.fridge,
    );

void main() {
  List<String> labels(double q, String unit) => [for (final c in usedChoices(item('卵', q, unit))) c.label];

  test('使った量の選択肢：数えられる物は1つずつ、1つだけ・重さの物は半分', () {
    expect(labels(10, '個'), ['減らさない', '1個', '2個', '3個', '4個', '5個', '全部']);
    expect(labels(2, 'パック'), ['減らさない', '1パック', '全部']);
    expect(labels(1, '本'), ['減らさない', '半分', '全部']);
    expect(labels(300, 'g'), ['減らさない', '半分', '全部']);
    expect(labels(500, 'ｍＬ'), ['減らさない', '半分', '全部']);
    expect(labels(0.5, '本'), ['減らさない', '全部']);
    expect(labels(1.5, '本'), ['減らさない', '半分', '全部']);
    expect(usedChoices(item('豚肉', 300, 'g'))[1].amount, 150);
  });

  test('最初に選ぶ量：使い切らないことが多い物・重さの物は減らさない', () {
    expect(initialUsed(item('鶏もも肉', 1, 'パック')), 1);
    expect(initialUsed(item('卵', 10, '個')), 1);
    expect(initialUsed(item('豆腐', 0.5, '丁')), 0.5);
    expect(initialUsed(item('食パン', 6, '枚')), 1);
    for (final i in [
      item('牛乳', 1, '本'),
      item('低脂肪牛乳', 2, '本'),
      item('キャベツ', 1, '玉'),
      item('ピザ用チーズ', 1, '袋'),
      item('豚こま', 300, 'g'),
      item('玉ねぎ', 1.5, '個'),
    ]) {
      expect(initialUsed(i), 0, reason: i.name);
    }
  });

  test('何回分か入った袋・パックは減らさない。1つずつ数えていれば1つ、肉・魚の1パックは全部', () {
    for (final i in [
      item('ベーコン', 1, 'パック'),
      item('ウインナー', 2, '袋'),
      item('ミニトマト', 1, 'パック'),
      item('ピーマン', 1, '袋'),
      item('卵', 1, 'パック'),
      item('たまご', 1, 'Ｐ'),
      item('玉ねぎ', 1, 'ネット'),
      item('バナナ', 1, '房'),
    ]) {
      expect(initialUsed(i), 0, reason: '${i.name} ${i.quantityLabel}');
    }
    expect(initialUsed(item('ウインナー', 6, '本')), 1);
    expect(initialUsed(item('ピーマン', 4, '個')), 1);
    for (final n in ['豚こま', '鮭', 'ほうれん草', 'しめじ']) {
      expect(initialUsed(item(n, 1, 'パック')), 1, reason: n);
    }
  });

  test('最初に選ぶ量は、いつも選択肢の中にあり、在庫を超えない', () {
    for (final name in dishIngredients.toSet()) {
      for (final unit in ['個', '本', 'パック', '枚', 'g', 'ml', 'kg', '']) {
        for (final q in [0.01, 0.25, 0.5, 1.0, 1.5, 2.0, 7.0, 300.0]) {
          final i = item(name, q, unit);
          final amounts = usedChoices(i).map((c) => c.amount).toList();
          expect(amounts, contains(initialUsed(i)), reason: '$name $q$unit');
          expect(amounts.toSet().length, amounts.length, reason: '$name $q$unit');
          expect(amounts.every((a) => a >= 0 && a <= q), isTrue, reason: '$name $q$unit');
        }
      }
    }
  });
}
