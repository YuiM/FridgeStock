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

    test('物の種類は最後の語で決める（「いちごジャム」をいちご＝3日にしない）', () {
      const cases = {
        'いちごジャム': 'ジャム',
        'みかんゼリー': 'ゼリー',
        'コーヒーゼリー': 'ゼリー',
        'メロンパン': '食パン',
        'バターロール': 'バターロール',
        'チーズケーキ': 'チーズケーキ',
        'トマト缶': 'トマト缶',
        'ミルクティー': 'ミルクティー',
        '唐揚げ用鶏肉': '鶏肉',
        // 後ろの「味」では決めない
        'ポテトチップス コンソメ': 'ポテトチップス',
        'ポテトチップスうすしお': 'ポテトチップス',
        'カップ麺 しょうゆ': 'カップ麺',
        // 後ろに量が付いて最後の語で決まらないときは、含まれるいちばん長い語
        '牛乳 1L': '牛乳',
      };
      for (final MapEntry(key: n, value: want) in cases.entries) {
        expect(FoodGuide.lookup(n)?.name, want, reason: n);
      }
    });

    test('買い物でよくある物に目安が出る', () {
      for (final n in [
        '低脂肪乳', 'ポカリ', '牛切り落とし', 'アスパラ', 'カット野菜', '唐揚げ', '寿司', 'サンドイッチ',
        'カップ麺', 'ケーキ', '焼肉のたれ', 'おせち', '伊達巻', '栗きんとん', '鏡餅',
      ]) {
        expect(FoodGuide.lookup(n), isNotNull, reason: n);
      }
    });

    test('estimate：「冷凍〜」は冷凍庫の目安にする。食材としては元のまま', () {
      for (final n in ['冷凍えび', '冷凍唐揚げ', 'れいとうコロッケ', '冷凍ピザ', '冷凍の何か']) {
        final g = FoodGuide.estimate(n)!;
        expect(g.location, StorageLocation.freezer, reason: n);
        expect(g.days, 30, reason: n);
      }
      expect(FoodGuide.estimate('冷凍うどん')!.name, '冷凍うどん');
      expect(FoodGuide.estimate('えび')!.location, StorageLocation.fridge);
      expect(FoodGuide.estimate('謎の食材'), isNull);
      expect(FoodGuide.lookup('冷凍えび')!.name, 'えび');
    });

    test('肉・魚が入った名前は、最後が野菜・調味料でも肉・魚の期限にする（確認役の指摘）', () {
      const cases = {
        'えびマヨ': 'えび',
        '海老マヨ': 'えび',
        'ぶり大根': 'ぶり',
        '手羽元大根': '手羽元',
        '豚バラ大根': '豚バラ',
        '鮭大根': '鮭',
        '鶏もも肉 生姜': '鶏もも肉',
        '鶏もも肉 にんにく': '鶏もも肉',
        '鶏むね肉 ポン酢': '鶏むね肉',
        '鶏もも肉 塩こしょう': '鶏もも肉',
        'ほうれん草ベーコン': 'ほうれん草',
        'たらこアボカド': 'たらこ',
      };
      for (final MapEntry(key: n, value: want) in cases.entries) {
        expect(FoodGuide.lookup(n)?.name, want, reason: n);
        expect(FoodGuide.estimate(n)?.name, want, reason: n);
      }
    });

    test('肉・魚・惣菜に何を組み合わせても、もとの物より長い期限・常温にならない（総当たり）', () {
      final foods = [for (final g in FoodGuide.all) for (final n in g.names) if (!n.startsWith('冷凍') && !n.startsWith('れいとう')) n];
      final dictionary = {for (final n in foods) normalizeFoodName(n)};
      final bad = <String>[];
      for (final g in FoodGuide.all) {
        if (!const {'meat', 'fish', 'prepared'}.contains(g.category)) continue;
        for (final a in g.names) {
          for (final b in foods) {
            for (final n in ['$aの$b', '$bの$a']) {
              if (dictionary.contains(normalizeFoodName(n))) continue; // 「とんかつソース」など、辞書にある別の物
              final e = FoodGuide.estimate(n);
              // 「鮭の卵」のように1文字の漢字だけの名前は、前から目安なし
              if (e == null && a.length == 1) continue;
              if (e == null || e.days == null || e.days! > g.days! || e.location == StorageLocation.pantry) {
                bad.add('$n → ${e?.name}（${e?.days}日）');
              }
            }
          }
        }
      }
      expect(bad, isEmpty);
    });

    test('切ってある果物・野菜は、丸ごとより短くする。食材としては元のまま', () {
      for (final n in ['カットメロン', 'カットパイナップル', 'カットマンゴー', 'カットすいか', 'すいか カット', 'カットフルーツ']) {
        final g = FoodGuide.estimate(n)!;
        expect((g.name, g.location, g.days), ('カットフルーツ', StorageLocation.fridge, 1), reason: n);
      }
      for (final n in ['カット野菜', 'カットキャベツ', 'カットトマト']) {
        expect(FoodGuide.estimate(n)!.days, 2, reason: n);
      }
      expect(FoodGuide.lookup('カットメロン')!.name, 'メロン');
      expect(FoodGuide.estimate('カットトマト缶')!.name, 'トマト缶');
      expect(FoodGuide.estimate('白菜 1/4カット')!.name, '白菜');
    });

    test('チューブの薬味・名前の一部が生ものに見える物を取り違えない（確認役の指摘）', () {
      expect(FoodGuide.lookup('にんにくチューブ')!.name, 'にんにくチューブ');
      expect(FoodGuide.lookup('しょうがチューブ')!.name, 'しょうがチューブ');
      expect(FoodGuide.matchesQuery('にんにくチューブ', 'わさび'), isFalse);
      for (final n in ['かつおだし', 'たこ焼き粉', '炊き込みご飯の素', 'とんかつソース']) {
        final g = FoodGuide.estimate(n)!;
        expect((g.location, g.days), (StorageLocation.pantry, null), reason: n);
      }
      expect(FoodGuide.estimate('ごはんですよ')!.days, 30);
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
