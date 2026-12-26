import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/bulk_add.dart';
import 'package:fridgestock/state/quick_add_store.dart';

void main() {
  final today = DateTime(2026, 12, 22);

  group('parseBulkNames', () {
    test('改行・読点・空白で分け、数量と単位を読む', () {
      final p = parseBulkNames('牛乳、卵 10個\n豆腐　ほうれん草,納豆×3\n豚肉300g');
      expect([for (final e in p) e.name], ['牛乳', '卵', '豆腐', 'ほうれん草', '納豆', '豚肉']);
      expect(p[0].quantity, isNull);
      expect((p[1].quantity, p[1].unit), (10, '個'));
      expect((p[4].quantity, p[4].unit), (3, null));
      expect((p[5].quantity, p[5].unit), (300, 'g'));
    });

    test('全角の数字・名前に付いた数量も読む。数量だけの語は前の名前に付ける', () {
      final p = parseBulkNames('牛乳２本 卵 ×2 10個');
      expect([for (final e in p) e.name], ['牛乳', '卵']);
      expect((p[0].quantity, p[0].unit), (2, '本'));
      // 2つ目の数量（10個）は、すでに数量のある卵には付けず捨てる
      expect((p[1].quantity, p[1].unit), (2, null));
    });

    test('数字で終わる名前は数量にしない。数量は単位か「×」があるとき、または空白で区切ったとき（確認役の指摘）', () {
      final p = parseBulkNames('ヤクルト1000、C1000レモン、ヤクルト 2本、豚肉300g');
      expect([for (final e in p) e.name], ['ヤクルト1000', 'C1000レモン', 'ヤクルト', '豚肉']);
      expect(p[0].quantity, isNull);
      expect(p[1].quantity, isNull);
      expect((p[2].quantity, p[2].unit), (2, '本'));
      expect((p[3].quantity, p[3].unit), (300, 'g'));
    });

    test('単位だけの語は前の名前につなげる（「ツナ 缶」→ ツナ缶）。数量付きなら数量（「ツナ 2缶」）', () {
      expect([for (final e in parseBulkNames('ツナ 缶')) e.name], ['ツナ缶']);
      final p = parseBulkNames('ツナ 2缶');
      expect((p.single.name, p.single.quantity, p.single.unit), ('ツナ', 2, '缶'));
    });

    test('区切り（読点・改行）をまたいで数量はつけない', () {
      final p = parseBulkNames('牛乳、2本');
      expect(p.single.name, '牛乳');
      expect(p.single.quantity, isNull);
    });

    test('空の行・区切りだけ・先頭の数量だけは無視する', () {
      expect(parseBulkNames('\n、、 \n'), isEmpty);
      expect([for (final e in parseBulkNames('3個 牛乳')) e.name], ['牛乳']);
    });
  });

  group('planBulkAdd', () {
    test('「冷凍〜」は冷凍庫に入れ、似ていても別の物は1品にまとめない', () {
      final entries = planBulkAdd('冷凍えび、ポカリ、アクエリアス、牛こま、牛切り落とし', null, today);
      expect([for (final e in entries) e.input.name], ['冷凍えび', 'ポカリ', 'アクエリアス', '牛こま', '牛切り落とし']);
      expect(entries.first.input.location, StorageLocation.freezer);
      expect(entries.first.input.expiryDate, today.add(const Duration(days: 30)));
      expect(entries.first.source, BulkSource.guide);
    });

    test('家族の履歴 → 辞書の目安 → 目安なし の順で中身を決める', () async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      await quickAdd.record(
        ItemInput(
          name: '牛乳',
          category: 'dairy',
          quantity: 2,
          unit: '本',
          location: StorageLocation.fridge,
          expiryDate: today.add(const Duration(days: 5)),
        ),
        now: today,
      );
      final plan = planBulkAdd('牛乳、たまご、謎の食材', quickAdd, today);
      expect([for (final e in plan) e.source], [BulkSource.history, BulkSource.guide, BulkSource.none]);
      expect(plan[0].input.quantity, 2);
      expect(plan[0].input.expiryDate, today.add(const Duration(days: 5)));
      expect(plan[0].summary(today), '乳製品・2本・冷蔵・5日後');
      expect(plan[1].input.category, 'egg');
      expect(plan[1].input.expiryDate, today.add(const Duration(days: 14)));
      expect(plan[2].summary(today), 'その他・1個・冷蔵・期限なし');
    });

    test('「カレーのルー」は惣菜のカレーではなく調味料（常温・期限なし）', () {
      final e = planBulkAdd('カレーのルー', null, today).single;
      expect((e.input.category, e.input.location, e.input.expiryDate), ('seasoning', StorageLocation.pantry, null));
    });

    test('書いた数量・単位は目安より優先する', () {
      final plan = planBulkAdd('卵 6個、牛乳1パック', null, today);
      expect((plan[0].input.quantity, plan[0].input.unit), (6, '個'));
      expect((plan[1].input.quantity, plan[1].input.unit), (1, 'パック'));
    });

    test('同じ物が2回出たら1品にまとめ、単位が同じなら数量を足す', () {
      final plan = planBulkAdd('卵 6個\nたまご\nタマゴ', null, today);
      expect(plan.single.name, '卵');
      expect(plan.single.input.quantity, 6);
      final same = planBulkAdd('卵 6個、卵 4個', null, today);
      expect(same.single.input.quantity, 10);
      // 辞書で別の物（低脂肪牛乳と牛乳）はまとめない
      expect(planBulkAdd('牛乳、低脂肪牛乳', null, today), hasLength(2));
    });

    test('同じ物でも単位が違えば別の品にする（「牛乳、牛乳 1L」。確認役の指摘）', () {
      final plan = planBulkAdd('牛乳、牛乳 1L', null, today);
      expect([for (final e in plan) (e.name, e.input.quantity, e.input.unit)], [('牛乳', 1, '本'), ('牛乳', 1, 'L')]);
    });

    test('入らなかった物を欄に戻す1行は、読み直すと同じ数量・単位になる', () {
      for (final text in ['卵 10個', '牛乳 2本', '豚肉 300g']) {
        final e = planBulkAdd(text, null, today).single;
        final again = planBulkAdd(bulkLineFor(e.input), null, today).single;
        expect((again.name, again.input.quantity, again.input.unit), (e.name, e.input.quantity, e.input.unit));
      }
      // 読めない単位は「×数量」で残す
      expect(
        bulkLineFor(const ItemInput(name: 'カレー', category: 'prepared', quantity: 2, unit: '人前', location: StorageLocation.fridge)),
        'カレー ×2',
      );
    });

    test('上限を超えた分は入れない', () {
      final text = List.generate(bulkAddLimit + 5, (i) => '食材${String.fromCharCode(0x4E00 + i)}').join('\n');
      expect(planBulkAdd(text, null, today), hasLength(bulkAddLimit));
      expect(bulkOverLimit(text, null, today), isTrue);
      expect(bulkOverLimit('牛乳', null, today), isFalse);
    });
  });
}
