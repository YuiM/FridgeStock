import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/api/api_client.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/quick_add_store.dart';

/// サーバー（家族の履歴）の代わり。backend と同じく回数を足し、名前の大文字小文字をまとめる
class FakeRemote implements QuickAddRemote {
  final Map<String, QuickAddTemplate> server = {};
  final List<String> calls = [];
  int? failWith;

  /// 指定すると、一覧の取得がこれを待つ（読み直しの途中に操作が入る場合を真似る）
  Completer<void>? holdFetch;

  void _check(String call) {
    calls.add(call);
    if (failWith != null) throw ApiException('fail', statusCode: failWith);
  }

  List<QuickAddTemplate> get _sorted => server.values.toList()..sort((a, b) => b.count.compareTo(a.count));

  @override
  Future<List<QuickAddTemplate>> fetch() async {
    _check('fetch');
    final snapshot = _sorted;
    if (holdFetch != null) await holdFetch!.future;
    return snapshot;
  }

  @override
  Future<QuickAddTemplate> record(QuickAddTemplate t) async {
    _check('record ${t.name}');
    final key = QuickAddStore.keyOf(t.name);
    final saved = QuickAddTemplate(
      name: t.name,
      category: t.category,
      quantity: t.quantity,
      unit: t.unit,
      location: t.location,
      expiryDays: t.expiryDays,
      count: (server[key]?.count ?? 0) + 1,
      lastUsed: t.lastUsed,
    );
    return server[key] = saved;
  }

  @override
  Future<QuickAddTemplate> restore(QuickAddTemplate t) async {
    _check('restore ${t.name}');
    return server[QuickAddStore.keyOf(t.name)] = t;
  }

  @override
  Future<void> forget(String name) async {
    _check('forget $name');
    server.remove(QuickAddStore.keyOf(name));
  }

  @override
  Future<List<QuickAddTemplate>> import(List<QuickAddTemplate> local) async {
    _check('import ${local.length}');
    for (final t in local) {
      final key = QuickAddStore.keyOf(t.name);
      final existing = server[key];
      server[key] = QuickAddTemplate.fromJson({
        ...t.toJson(),
        'count': t.count + (existing?.count ?? 0),
      });
    }
    return _sorted;
  }
}

QuickAddTemplate _template(String name, {int count = 1}) => QuickAddTemplate(
      name: name,
      category: 'other',
      quantity: 1,
      unit: '個',
      location: StorageLocation.fridge,
      count: count,
      lastUsed: DateTime.utc(2026, 12, 1),
    );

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

  group('家族の変更がすぐ届く（F-033）での読み直し', () {
    test('読み直しの途中に追加しても、古い一覧で上書きしない', () async {
      final remote = FakeRemote()..server['牛乳'] = _template('牛乳', count: 2);
      final store = QuickAddStore(MemoryQuickAddStorage(), remote: remote);
      await store.load();

      remote.holdFetch = Completer<void>();
      final syncing = store.refresh(); // 30秒ごとの読み直しが通信中
      await store.record(_input('牛乳'), now: now); // その間に「買った」
      expect(store.suggestions().single.count, 3);
      remote.holdFetch!.complete();
      await syncing;
      expect(store.suggestions().single.count, 3, reason: '取得し始めたときの一覧（2回）に戻さない');

      remote.holdFetch = null;
      await store.refresh();
      expect(store.suggestions().single.count, 3);
    });

    test('読み直しの途中に候補から外しても、外した物が戻ってこない', () async {
      final remote = FakeRemote()..server['牛乳'] = _template('牛乳', count: 2);
      final store = QuickAddStore(MemoryQuickAddStorage(), remote: remote);
      await store.load();

      remote.holdFetch = Completer<void>();
      final syncing = store.refresh();
      await store.forget('牛乳');
      remote.holdFetch!.complete();
      await syncing;
      expect(store.suggestions(), isEmpty);
    });

    test('中身が変わらない読み直しでは描き直さず、端末の写しも書き直さない', () async {
      final storage = MemoryQuickAddStorage();
      final remote = FakeRemote()..server['牛乳'] = _template('牛乳', count: 2);
      final store = QuickAddStore(storage, remote: remote);
      await store.load();
      var notified = 0;
      store.addListener(() => notified++);
      final saved = storage.value;
      storage.value = null;

      await store.refresh();
      await store.refresh();
      expect(notified, 0);
      expect(storage.value, isNull);

      remote.server['卵'] = _template('卵', count: 1);
      await store.refresh();
      expect(notified, 1);
      expect(storage.value, isNotNull);
      expect(saved, isNotNull);
    });
  });

  group('家族で共有（F-013）', () {
    test('ほかの家族が追加した物も候補に出る', () async {
      final remote = FakeRemote()..server['卵'] = _template('卵', count: 3);
      final store = QuickAddStore(MemoryQuickAddStorage(), remote: remote);
      await store.load();
      expect(store.suggestions().map((t) => t.name), ['卵']);
      expect(remote.calls, ['fetch'], reason: '端末の履歴がないときは合流させない');

      // 料理担当が牛乳を足したあと、引っぱって更新すると出る
      remote.server['牛乳'] = _template('牛乳', count: 5);
      await store.refresh();
      expect(store.suggestions().map((t) => t.name), ['牛乳', '卵']);
    });

    test('端末に残っていた履歴は一度だけ家族の履歴に合流させる', () async {
      final storage = MemoryQuickAddStorage();
      await QuickAddStore(storage).record(_input('牛乳'), now: now);
      final remote = FakeRemote()..server['牛乳'] = _template('牛乳', count: 2);
      final store = QuickAddStore(storage, remote: remote);
      await store.load();
      expect(remote.calls, ['import 1']);
      expect(store.suggestions().single.count, 3);
      expect(storage.imported, isTrue);

      // 次に開いたときは読むだけ（二重に数えない）
      final again = QuickAddStore(storage, remote: remote);
      await again.load();
      expect(remote.calls, ['import 1', 'fetch']);
      expect(again.suggestions().single.count, 3);
    });

    test('追加・取り消し・候補から外すが家族の履歴に届く', () async {
      final remote = FakeRemote()..server['牛乳'] = _template('牛乳', count: 2);
      final store = QuickAddStore(MemoryQuickAddStorage(), remote: remote);
      await store.load();

      final previous = await store.record(_input('牛乳'), now: now);
      expect(remote.server['牛乳']!.count, 3);
      expect(store.suggestions().single.count, 3);
      await store.undo('牛乳', previous);
      expect(remote.server['牛乳']!.count, 2);

      final first = await store.record(_input('納豆'), now: now);
      expect(first, isNull);
      await store.undo('納豆', first);
      expect(remote.server.containsKey('納豆'), isFalse);

      await store.forget('牛乳');
      expect(remote.server, isEmpty);
      expect(remote.calls.last, 'forget 牛乳');
    });

    test('つながらないときは端末の写しで続け、次に合流させる', () async {
      final storage = MemoryQuickAddStorage();
      final remote = FakeRemote()..failWith = 500;
      final store = QuickAddStore(storage, remote: remote);
      await store.load();
      await store.record(_input('牛乳'), now: now);
      expect(store.suggestions().single.name, '牛乳');
      expect(remote.calls, ['fetch'], reason: '合流前の追加は送らない（合流で二重に数えないため）');
      expect(storage.imported, isFalse);

      remote.failWith = null;
      await store.refresh();
      expect(remote.calls.last, 'import 1');
      expect(remote.server['牛乳']!.count, 1);
    });

    test('古いサーバー（API がない）なら端末の中だけで覚える', () async {
      final remote = FakeRemote()..failWith = 404;
      final store = QuickAddStore(MemoryQuickAddStorage(), remote: remote);
      await store.load();
      await store.record(_input('牛乳'), now: now);
      await store.refresh();
      expect(remote.calls, ['fetch']);
      expect(store.suggestions().single.count, 1);
    });

    test('家族を抜けたら端末の写しと合流済みの印を消す（家族の履歴は残す）', () async {
      final storage = MemoryQuickAddStorage();
      final remote = FakeRemote()..server['卵'] = _template('卵');
      final store = QuickAddStore(storage, remote: remote);
      await store.load();
      await store.clear();
      expect(store.suggestions(), isEmpty);
      expect(storage.imported, isFalse);
      expect(remote.server.keys, ['卵']);
    });

    test('日時は UTC で送る（サーバーが読める形）', () {
      final t = QuickAddTemplate.fromJson({..._template('卵').toJson(), 'last_used': '2026-12-08T19:30:00'});
      expect(t.toJson()['last_used'], endsWith('Z'));
    });
  });
}
