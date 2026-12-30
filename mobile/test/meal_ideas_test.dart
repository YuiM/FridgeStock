import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/food_guide.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/models/meal_ideas.dart';

final today = DateTime(2026, 12, 24, 18);
var _seq = 0;

Item item(String name, int? days, {double quantity = 1, String category = 'other'}) => Item(
      id: '${++_seq}',
      name: name,
      category: category,
      quantity: quantity,
      unit: '個',
      location: StorageLocation.fridge,
      expiryDate: days == null ? null : DateTime(2026, 12, 24 + days),
    );

void main() {
  test('早めに使う物：今日〜3日後だけを期限の近い順に（期限切れ・期限なし・数量0は入れない）', () {
    final soon = useSoonItems([
      item('豆腐', 3),
      item('牛乳', 0),
      item('卵', 4),
      item('鶏肉', -1),
      item('米', null),
      item('納豆', 1, quantity: 0),
    ], today);
    expect(soon.map((i) => i.name), ['牛乳', '豆腐']);
  });

  test('家にある材料だけで作れる物を先に、期限が近い物を多く使う順に出す', () {
    final ideas = mealIdeas([item('低脂肪牛乳', 1), item('ほうれんそう', 2), item('たまご', 10)], today);
    expect(ideas.first.name, '青菜のクリーム煮');
    expect(ideas.first.uses, ['ほうれんそう', '低脂肪牛乳']);
    expect(ideas.first.soonCount, 2);
    expect(ideas.first.missing, isEmpty);
    final missing = [for (final i in ideas) i.missing.length];
    expect(missing, [...missing]..sort());
    expect(missing.every((m) => m <= 1), isTrue);
  });

  test('同じくらい使えるなら、期限がいちばん近い物を使う献立を先に出す', () {
    final ideas = mealIdeas([item('豚こま', 0), item('牛乳', 1), item('ほうれん草', 2)], today);
    expect(ideas.first.name, '豚肉と青菜の炒め物');
    expect(ideas[1].name, '青菜のクリーム煮');
  });

  test('期限が近い物を使わない献立は出さない。近い物がなければ何も出さない', () {
    expect(mealIdeas([item('豚こま', 10), item('キャベツ', 9)], today), isEmpty);
    final ideas = mealIdeas([item('豚こま', 10), item('キャベツ', 9), item('もやし', 1)], today, limit: 100);
    expect(ideas, isNotEmpty);
    expect(ideas.every((i) => i.uses.contains('もやし')), isTrue);
  });

  test('期限切れの物は材料に数えない（食べるのをすすめない）', () {
    final ideas = mealIdeas([item('牛乳', 1), item('ほうれん草', -1)], today, limit: 100);
    expect(ideas.any((i) => i.uses.contains('ほうれん草')), isFalse);
  });

  test('惣菜・飲み物として登録された物は材料とみなさない', () {
    expect(mealIdeas([item('鶏肉の煮物', 1, category: 'prepared')], today), isEmpty);
    expect(mealIdeas([item('コーヒー牛乳', 1, category: 'drink'), item('いちご', 9)], today), isEmpty);
  });

  test('加工品・料理は材料とみなさない（分類が「その他」でも）', () {
    for (final n in [
      'サラダチキン', 'フライドチキン', 'チキンカレー', 'たまごサンド', 'ゆでたまご', 'スモークサーモン',
      'ミルクプリン', 'ミルクティー', 'コーヒー牛乳', 'メロンパン', '鶏肉の煮物', 'えびフライ', '杏仁豆腐',
    ]) {
      expect(mealIdeas([item(n, 1)], today, limit: 100), isEmpty, reason: n);
    }
  });

  test('ほかの食材と組み合わせた料理は、生の材料とみなさない（確認役の指摘）', () {
    for (final n in ['ぶり大根', '手羽元大根', '豚バラ大根', '鮭大根', 'えびマヨ', 'ほうれん草ベーコン', 'バター豚肉']) {
      expect(mealIdeas([item(n, 1)], today, limit: 100), isEmpty, reason: n);
    }
    expect(mealIdeas([item('塩さば', 1)], today, limit: 100), isNotEmpty);
  });

  test('産地・種類・量・切り方が付いていても材料とみなす', () {
    const cases = {
      '鶏もも肉': 'から揚げ',
      '国産鶏もも肉 300g': 'から揚げ',
      'チキン': 'から揚げ',
      '卵': 'オムレツ',
      'たまご': 'オムレツ',
      '低脂肪牛乳': '青菜のクリーム煮',
      '牛乳 1L': '青菜のクリーム煮',
      '食パン': 'ピザトースト',
      '超熟食パン（6枚切り）': 'ピザトースト',
      '木綿豆腐': '豆腐ステーキ',
      '塩鮭': '鮭のムニエル',
      '鮭の切り身': '鮭のムニエル',
      '豚こま切れ肉': '豚キムチ',
      '豚バラ薄切り肉': '豚キムチ',
      'しょうが焼き用豚肉': '豚キムチ',
    };
    for (final MapEntry(key: n, value: dish) in cases.entries) {
      final names = mealIdeas([item(n, 1)], today, limit: 100).map((i) => i.name);
      expect(names, contains(dish), reason: n);
    }
  });

  test('献立の材料は、すべて辞書の表示名と同じ', () {
    final names = {for (final g in FoodGuide.all) g.name};
    expect(dishIngredients.where((n) => !names.contains(n)), isEmpty);
  });

  test('1つの献立の中で、同じ材料を2回挙げない（「作った」で同じ在庫を二重に減らさないように）', () {
    for (final needs in dishNeeds) {
      final foods = needs.expand((n) => n.split('|')).toList();
      expect(foods.toSet().length, foods.length, reason: '$needs');
    }
  });
}
