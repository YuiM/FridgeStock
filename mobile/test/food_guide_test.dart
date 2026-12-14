import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/food_guide.dart';
import 'package:fridgestock/models/item.dart';

void main() {
  group('normalizeFoodName', () {
    test('カタカナ・全角英数字・空白・大文字をそろえる', () {
      expect(normalizeFoodName(' タマゴ '), 'たまご');
      expect(normalizeFoodName('ＢＢＱ　ソース'), 'bbqそーす');
    });
  });

  group('FoodGuide.lookup', () {
    test('名前・読み・カタカナで同じ目安が引ける', () {
      for (final name in ['牛乳', 'ぎゅうにゅう', 'ギュウニュウ', ' 牛乳 ']) {
        final g = FoodGuide.lookup(name)!;
        expect(g.name, '牛乳', reason: name);
        expect(g.category, 'dairy');
        expect(g.unit, '本');
        expect(g.location, StorageLocation.fridge);
        expect(g.days, 7);
      }
      expect(FoodGuide.lookup('たまご')!.name, '卵');
      expect(FoodGuide.lookup('卵')!.category, 'egg');
    });

    test('名前に含まれるいちばん長い語で引く', () {
      expect(FoodGuide.lookup('低脂肪牛乳')!.name, '牛乳');
      expect(FoodGuide.lookup('新玉ねぎ')!.name, '玉ねぎ');
      expect(FoodGuide.lookup('国産鶏むね肉')!.name, '鶏むね肉');
      expect(FoodGuide.lookup('塩鮭')!.name, '鮭');
    });

    test('1文字の語は完全一致だけ（「水ようかん」を水にしない）', () {
      expect(FoodGuide.lookup('水')!.category, 'drink');
      expect(FoodGuide.lookup('水ようかん'), isNull);
      expect(FoodGuide.lookup('水菜')!.category, 'vegetable');
    });

    test('知らない名前・空は null', () {
      expect(FoodGuide.lookup('謎の食材'), isNull);
      expect(FoodGuide.lookup('  '), isNull);
    });

    test('辞書の名前・読みに重複がなく、カテゴリはすべて実在する', () {
      final seen = <String, String>{};
      for (final g in FoodGuide.all) {
        expect(Category.all.any((c) => c.key == g.category), isTrue, reason: g.name);
        for (final n in g.names) {
          final k = normalizeFoodName(n);
          expect(seen.containsKey(k), isFalse, reason: '「$n」が「${seen[k]}」と重複');
          seen[k] = g.name;
        }
      }
    });
  });

  group('FoodGuide.suggest（名前の候補）', () {
    List<String> names(String q) => FoodGuide.suggest(q).map((g) => g.name).toList();

    test('読みの頭で候補が出る（「ぎゅ」→ 牛乳・牛肉）', () {
      expect(names('ぎゅ'), containsAll(['牛乳', '牛肉']));
      expect(names('ギュ'), containsAll(['牛乳', '牛肉']));
      expect(names('たま'), containsAll(['卵', '玉ねぎ']));
    });

    test('別の物の名前で候補を出さない（「とり」でコンソメ、「から」でわさびを出さない）', () {
      expect(names('とり'), containsAll(['鶏肉', '鶏もも肉', '鶏ガラスープの素']));
      expect(names('とり'), isNot(contains('コンソメ')));
      expect(names('から'), contains('からし'));
      expect(names('から'), isNot(contains('わさび')));
    });

    test('頭が合うものを先に、2文字以上なら途中に含むものも後ろに出す', () {
      final r = names('にく');
      expect(r, isNotEmpty);
      expect(r, contains('鶏肉'));
      expect(names('ちー').first, 'チーズ');
    });

    test('打ち終えた名前そのものは出さない・空や知らない語は空・件数の上限', () {
      expect(names('牛乳'), isNot(contains('牛乳')));
      expect(names(''), isEmpty);
      expect(names('ゞゞ'), isEmpty);
      expect(FoodGuide.suggest('れ', limit: 3).length, lessThanOrEqualTo(3));
    });
  });

  group('FoodGuide.matchesQuery（検索の表記ゆれ）', () {
    test('読み・カタカナ・部分一致で当たる', () {
      expect(FoodGuide.matchesQuery('卵', 'たまご'), isTrue);
      expect(FoodGuide.matchesQuery('卵', 'タマ'), isTrue);
      expect(FoodGuide.matchesQuery('牛乳', 'ぎゅう'), isTrue);
      expect(FoodGuide.matchesQuery('タマゴ', 'たまご'), isTrue);
      expect(FoodGuide.matchesQuery('低脂肪牛乳', '牛乳'), isTrue);
      expect(FoodGuide.matchesQuery('ヨーグルト', ''), isTrue);
    });

    test('関係ない物には当たらない', () {
      expect(FoodGuide.matchesQuery('牛乳', 'たまご'), isFalse);
      expect(FoodGuide.matchesQuery('謎の食材', 'たまご'), isFalse);
    });
  });
}
