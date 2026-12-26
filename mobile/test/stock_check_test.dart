import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/quick_add_store.dart';
import 'package:fridgestock/state/stock_check.dart';

final today = DateTime(2026, 12, 18);

Item item(String id, String name, {double quantity = 1, String unit = '個', int? days, StorageLocation location = StorageLocation.fridge}) =>
    Item(
      id: id,
      name: name,
      category: 'other',
      quantity: quantity,
      unit: unit,
      location: location,
      expiryDate: days == null ? null : today.add(Duration(days: days)),
    );

QuickAddTemplate t(String name, {double quantity = 1, String unit = '個', int count = 1, DateTime? at}) =>
    QuickAddTemplate(
      name: name,
      category: 'other',
      quantity: quantity,
      unit: unit,
      location: StorageLocation.fridge,
      count: count,
      lastUsed: at ?? DateTime(2026, 12, 10),
    );

void main() {
  group('checkStock', () {
    test('家になければ「家にありません」', () {
      final c = checkStock('卵', [item('1', '牛乳')]);
      expect(c.inStock, isFalse);
      expect(c.answer, '家にありません');
      expect(c.amount, isNull);
      expect(c.nearestExpiry(today), isNull);
    });

    test('1件なら名前・量・場所と期限', () {
      final c = checkStock('ぎゅうにゅう', [item('1', '牛乳', unit: '本', days: -2)]);
      expect(c.answer, '家にあります');
      expect(c.amount, '牛乳 1本（冷蔵）');
      expect(c.nearestExpiry(today), '期限は2日超過');
    });

    test('同じ名前・単位なら合計、期限の近い順（期限なしは後ろ）', () {
      final c = checkStock('卵', [item('1', '卵', quantity: 6), item('2', '卵', quantity: 4, days: 3)]);
      expect(c.matches.first.id, '2');
      expect(c.amount, '卵 2件・計 10個');
      expect(c.nearestExpiry(today), 'いちばん近い期限はあと3日');
    });

    test('名前がそろわなければ合計を出さず、期限の近い物の名前を添える', () {
      final c = checkStock('ぎゅう', [item('1', '牛肉', unit: 'パック', days: 1), item('2', '牛乳', unit: '本', days: 5)]);
      expect(c.amount, '2件');
      expect(c.nearestExpiry(today), 'いちばん近い期限は明日まで（牛肉）');
    });

    test('単位がそろわなければ合計を出さない', () {
      final c = checkStock('卵', [item('1', '卵', quantity: 6), item('2', '卵', quantity: 1, unit: 'パック')]);
      expect(c.amount, '卵 2件');
      expect(c.nearestExpiry(today), isNull);
    });

    test('絞り込んだ場所以外にある件数', () {
      final c = checkStock('卵', [item('1', '卵'), item('2', '卵', location: StorageLocation.freezer)]);
      expect(c.hiddenBy(null), 0);
      expect(c.hiddenBy(StorageLocation.fridge), 1);
      expect(c.hiddenBy(StorageLocation.pantry), 2);
    });
  });

  group('historyFor', () {
    test('読み・カタカナでも同じ物の履歴を見つける', () {
      expect(historyFor('たまご', [t('牛乳'), t('卵', quantity: 10)])?.name, '卵');
      expect(historyFor('タマゴ', [t('卵')])?.name, '卵');
    });

    test('同じ名前を、回数の多い部分一致より先に', () {
      final h = [t('低脂肪牛乳', count: 9), t('牛乳', count: 1)];
      expect(historyFor('牛乳', h)?.name, '牛乳');
    });

    test('部分一致だけなら回数の多い物', () {
      final h = [t('牛肉', count: 2), t('牛乳', count: 5)];
      expect(historyFor('ぎゅう', h)?.name, '牛乳');
    });

    test('見つからなければ null、空の言葉も null', () {
      expect(historyFor('アイス', [t('牛乳')]), isNull);
      expect(historyFor('  ', [t('牛乳')]), isNull);
    });

    test('前回の一言', () {
      expect(lastBoughtLabel(t('卵', quantity: 10, at: DateTime(2026, 12, 10, 9))), '前回 10個（12/10）');
    });
  });

  group('olderStockNote', () {
    test('前の分がなければ null', () {
      expect(olderStockNote(const [], today), isNull);
    });

    test('期限のいちばん近い物と、ほかの件数', () {
      expect(olderStockNote([item('1', '牛乳', unit: '本', days: -2)], today), '家に前の分 1本（2日超過）もあります');
      expect(
        olderStockNote([item('1', '卵', quantity: 6), item('2', '卵', quantity: 2, days: 1)], today),
        '家に前の分 2個（明日まで）ほか1件もあります',
      );
    });
  });
}
