import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/quick_add_store.dart';

ItemInput _input(String name, {DateTime? expiry, double quantity = 1}) => ItemInput(
      name: name,
      category: 'dairy',
      quantity: quantity,
      unit: '本',
      location: StorageLocation.fridge,
      expiryDate: expiry,
    );

void main() {
  final now = DateTime(2026, 12, 8, 19, 30);

  test('回数が多い順、同じなら最近の順に並ぶ', () async {
    final store = QuickAddStore(MemoryQuickAddStorage());
    await store.record(_input('牛乳'), now: now);
    await store.record(_input('卵'), now: now.add(const Duration(minutes: 1)));
    await store.record(_input('豆腐'), now: now.add(const Duration(minutes: 2)));
    await store.record(_input('牛乳'), now: now.add(const Duration(minutes: 3)));
    expect(store.suggestions().map((t) => t.name), ['牛乳', '豆腐', '卵']);
    expect(store.suggestions(limit: 2), hasLength(2));
  });

  test('期限は「追加した日から何日」で覚え、次は今日からの日付にする', () async {
    final store = QuickAddStore(MemoryQuickAddStorage());
    await store.record(_input('牛乳', expiry: DateTime(2026, 12, 15)), now: now);
    final t = store.suggestions().single;
    expect(t.expiryDays, 7);
    expect(t.toInput(DateTime(2026, 12, 20, 8)).expiryDate, DateTime(2026, 12, 27));
    // 期限切れの日付で登録したものは目安にしない
    await store.record(_input('牛乳', expiry: DateTime(2026, 12, 1)), now: now);
    expect(store.suggestions().single.expiryDays, isNull);
  });

  test('名前は前後の空白と大文字小文字を無視してまとめる', () async {
    final store = QuickAddStore(MemoryQuickAddStorage());
    await store.record(_input('Coke'), now: now);
    await store.record(_input(' coke '), now: now);
    expect(store.suggestions().single.count, 2);
  });

  test('取り消すと前の状態に戻る（初めてなら消える）', () async {
    final store = QuickAddStore(MemoryQuickAddStorage());
    final first = await store.record(_input('牛乳'), now: now);
    expect(first, isNull);
    final second = await store.record(_input('牛乳', quantity: 2), now: now);
    await store.undo('牛乳', second);
    expect(store.suggestions().single.count, 1);
    expect(store.suggestions().single.quantity, 1);
    await store.undo('牛乳', first);
    expect(store.suggestions(), isEmpty);
  });

  test('保存して読み直せる。家族を抜けたら消える', () async {
    final storage = MemoryQuickAddStorage();
    final store = QuickAddStore(storage);
    await store.record(_input('牛乳', expiry: DateTime(2026, 12, 10)), now: now);
    final reloaded = QuickAddStore(storage);
    await reloaded.load();
    expect(reloaded.suggestions().single.name, '牛乳');
    expect(reloaded.suggestions().single.expiryDays, 2);
    await reloaded.clear();
    expect(reloaded.suggestions(), isEmpty);
    expect(storage.value, isNull);
  });

  test('壊れた履歴は捨てる', () async {
    final storage = MemoryQuickAddStorage()..value = '{not json';
    final store = QuickAddStore(storage);
    await store.load();
    expect(store.suggestions(), isEmpty);
  });

  test('覚えるのは最大件数まで（古い物から忘れる）', () async {
    final store = QuickAddStore(MemoryQuickAddStorage());
    for (var i = 0; i < QuickAddStore.maxEntries + 5; i++) {
      await store.record(_input('品$i'), now: now.add(Duration(minutes: i)));
    }
    final names = store.suggestions(limit: 100).map((t) => t.name).toSet();
    expect(names, hasLength(QuickAddStore.maxEntries));
    expect(names.contains('品0'), isFalse);
    expect(names.contains('品${QuickAddStore.maxEntries + 4}'), isTrue);
  });
}
