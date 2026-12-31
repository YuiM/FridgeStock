import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/api/api_client.dart';
import 'package:fridgestock/main.dart';
import 'package:fridgestock/screens/home_screen.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/inventory_store.dart';
import 'package:fridgestock/state/quick_add_store.dart';
import 'package:fridgestock/state/session_store.dart';
import 'package:fridgestock/widgets/item_tile.dart';
import 'package:fridgestock/widgets/snack.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// メモリ上で backend の動きを真似るフェイク
class FakeBackend {
  final items = <Map<String, dynamic>>[];
  int _seq = 0;
  int patchCount = 0;

  /// true のあいだ、サーバーが一時的に落ちている（電波が悪い）ことを真似る
  bool down = false;

  /// これだけ在庫を作ったら落ちる（まとめて追加の途中の失敗を真似る）。null なら落ちない
  int? downAfterCreates;

  /// true なら「使った」が届いた直後に落ちる
  bool downAfterConsume = false;

  /// 「使った」が届いたあとの返事が、これだけ遅くなる
  Duration? delayAfterConsume;

  /// ここに入れた操作（「POST /api/items」の形）は、サーバーに届くが、返事が途中で切れる（F-050）
  final loseReply = <String>{};

  /// ここに入れた操作は、サーバーに断られる
  final refuse = <String>{};

  /// 「使った」が届いた在庫の id（届いた順）
  final consumed = <String>[];

  /// この id の在庫の「使った」だけ、サーバーに断られる
  String? refuseConsumeOf;

  /// 返事が届くまでの時間（弱い電波を真似る）
  Duration delay = Duration.zero;

  /// 在庫一覧を読まれた回数（F-033：読み直しの回数を数える）
  int itemsFetches = 0;

  /// 捨てた記録（F-004）。null にすると捨てた物の API がない古いサーバーを真似る
  List<Map<String, dynamic>>? discards = [];

  /// この7日の記録（F-024）。null にすると読めない
  Map<String, dynamic>? activity = {
    'days': 7,
    'today': '2026-12-29',
    'active_days': <String>[],
    'added': 0,
    'discarded': 0,
    'discarded_before': 0,
  };

  /// 有効なトークン（家族参加済みの端末）
  final tokens = <String>{};
  String inviteCode = 'ABCD-EFGH';
  String householdName = 'テスト家';

  MockClient get client => MockClient((req) async {
        final op = '${req.method} ${req.url.path.replaceAll(RegExp(r'(?<=/items/)\w+'), ':id')}';
        if (refuse.contains(op) || req.url.path == '/api/items/$refuseConsumeOf/consume') return _json({'error': '断られました'}, 500);
        final res = await _handle(req);
        if (loseReply.contains(op)) throw http.ClientException('接続が切れました');
        return res;
      });

  Future<http.Response> _handle(http.Request req) async {
        if (delay > Duration.zero) await Future<void>.delayed(delay);
        final path = req.url.path;
        final body = req.body.isEmpty ? null : jsonDecode(req.body);
        if (req.method == 'POST' && path == '/api/households') {
          householdName = body['name'] as String;
          return _json(_session(), 201);
        }
        if (req.method == 'POST' && path == '/api/households/join') {
          final code = (body['invite_code'] as String).toUpperCase().replaceAll('-', '');
          if (code != inviteCode.replaceAll('-', '')) {
            return _json({'error': '招待コードが正しくありません'}, 400);
          }
          return _json(_session());
        }
        if (down) return _json({'error': 'サーバーにつながりません'}, 503);
        final auth = req.headers['authorization'];
        if (auth == null || !tokens.contains(auth.replaceFirst('Bearer ', ''))) {
          return _json({'error': '家族に参加していないか、参加が取り消されています'}, 401);
        }
        if (req.method == 'GET' && path == '/api/household') return _json(_household());
        if (req.method == 'POST' && path == '/api/household/invite-code') {
          inviteCode = 'WXYZ-2345';
          return _json(_household());
        }
        if (req.method == 'DELETE' && path == '/api/session') {
          tokens.remove(auth.replaceFirst('Bearer ', ''));
          return http.Response('', 204);
        }
        if (req.method == 'GET' && path == '/api/items') {
          itemsFetches++;
          final loc = req.url.queryParameters['location'];
          final q = req.url.queryParameters['q'];
          return _json(items
              .where((i) => loc == null || i['location'] == loc)
              .where((i) => q == null || (i['name'] as String).contains(q))
              .toList());
        }
        if (req.method == 'GET' && path == '/api/summary') {
          return _json({'total': items.length, 'expired': 0, 'expiring_soon': 0, 'by_location': []});
        }
        if (req.method == 'POST' && path == '/api/items') {
          if (downAfterCreates != null && downAfterCreates! <= 0) {
            return _json({'error': 'サーバーにつながりません'}, 503);
          }
          if (downAfterCreates != null) downAfterCreates = downAfterCreates! - 1;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final item = {...body, 'id': '${++_seq}'};
          items.add(item);
          return _json(item, 201);
        }
        final del = RegExp(r'^/api/items/(\w+)$').firstMatch(path);
        if (req.method == 'PATCH' && del != null) {
          patchCount++;
          final item = items.firstWhere((i) => i['id'] == del.group(1));
          item.addAll(jsonDecode(req.body) as Map<String, dynamic>);
          return _json(item);
        }
        if (req.method == 'DELETE' && del != null) {
          items.removeWhere((i) => i['id'] == del.group(1));
          return http.Response('', 204);
        }
        final consume = RegExp(r'^/api/items/(\w+)/consume$').firstMatch(path);
        if (req.method == 'POST' && consume != null) {
          consumed.add(consume.group(1)!);
          final item = items.firstWhere((i) => i['id'] == consume.group(1));
          final amount = (jsonDecode(req.body)['amount'] as num).toDouble();
          item['quantity'] = (item['quantity'] as num) - amount;
          if (downAfterConsume) down = true;
          delay = delayAfterConsume ?? delay;
          if ((item['quantity'] as num) <= 0) {
            items.remove(item);
            return http.Response('', 204);
          }
          return _json(item);
        }
        final discard = RegExp(r'^/api/items/(\w+)/discard$').firstMatch(path);
        if (req.method == 'POST' && discard != null && discards != null) {
          final item = items.firstWhere((i) => i['id'] == discard.group(1));
          final have = item['quantity'] as num;
          final asked = (body as Map<String, dynamic>?)?['amount'] as num?;
          final amount = asked == null || asked > have ? have : asked;
          final record = {
            'id': 'd${++_seq}',
            'name': item['name'],
            'quantity': amount,
            'unit': item['unit'] ?? '個',
            'discarded_at': DateTime.now().toUtc().toIso8601String(),
          };
          discards!.add(record);
          if (have - amount <= 0) {
            items.remove(item);
            return _json({'item': null, 'discard': record});
          }
          item['quantity'] = have - amount;
          return _json({'item': item, 'discard': record});
        }
        final delDiscard = RegExp(r'^/api/discards/(\w+)$').firstMatch(path);
        if (req.method == 'DELETE' && delDiscard != null && discards != null) {
          discards!.removeWhere((d) => d['id'] == delDiscard.group(1));
          return http.Response('', 204);
        }
        if (req.method == 'GET' && path == '/api/activity' && activity != null) return _json(activity!);
        if (req.method == 'GET' && path == '/api/discards/summary' && discards != null) {
          final byName = <String, List<Map<String, dynamic>>>{};
          for (final d in discards!) {
            byName.putIfAbsent(d['name'] as String, () => []).add(d);
          }
          final limit = int.tryParse(req.url.queryParameters['limit'] ?? '') ?? 5;
          return _json({
            'days': 30,
            'count': discards!.length,
            'top': [
              for (final e in byName.entries.take(limit))
                {
                  'name': e.key,
                  'times': e.value.length,
                  'quantity': e.value.fold<num>(0, (sum, d) => sum + (d['quantity'] as num)),
                  'unit': e.value.first['unit'] ?? '個',
                  'last_discarded_at': e.value.map((d) => d['discarded_at'] as String).reduce((a, b) => a.compareTo(b) > 0 ? a : b),
                },
            ],
          });
        }
        return http.Response('not found', 404);
      }

  Map<String, dynamic> _household() => {
        'id': 'h1',
        'name': householdName,
        'invite_code': inviteCode,
        'device_count': tokens.length,
      };

  Map<String, dynamic> _session() {
    final token = 'token-${tokens.length + 1}';
    tokens.add(token);
    return {'household': _household(), 'token': token};
  }

  void seed(String name, {String location = 'fridge', num quantity = 1, String? expiry, String unit = '個'}) =>
      items.add({
        'id': '${++_seq}',
        'name': name,
        'category': 'other',
        'quantity': quantity,
        'unit': unit,
        'location': location,
        'expiry_date': expiry,
        'note': null,
      });

  static http.Response _json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);
}

class MemoryTokenStorage implements TokenStorage {
  MemoryTokenStorage([this.token]);
  String? token;
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String t) async => token = t;
  @override
  Future<void> clear() async => token = null;
}

/// [signedIn] が true なら、家族参加済みの端末として起動する
Future<(FakeBackend, MemoryTokenStorage)> pumpApp(
  WidgetTester tester, {
  void Function(FakeBackend)? setup,
  bool signedIn = true,
  QuickAddStore? quickAdd,
}) async {
  final backend = FakeBackend();
  setup?.call(backend);
  final storage = MemoryTokenStorage();
  if (signedIn) {
    backend.tokens.add('existing');
    storage.token = 'existing';
  }
  final api = ApiClient(baseUrl: 'http://test', client: backend.client);
  final session = SessionStore(api, storage);
  final inventory = InventoryStore(api, onUnauthorized: session.signOutLocally);
  await session.init();
  await tester.pumpWidget(
      FridgeStockApp(session: session, inventory: inventory, quickAdd: quickAdd));
  await tester.pumpAndSettle();
  return (backend, storage);
}

/// 一覧の行の「使った」（使い切った直後に残している行の分は数えない）
Finder findConsume() => find.descendant(of: find.byType(ItemTile), matching: find.text('使った'));

/// ホームの検索欄に打つ
Future<void> search(WidgetTester tester, String q) async {
  await tester.enterText(find.byKey(const ValueKey('home-search')), q);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('空のときは案内を表示', (tester) async {
    await pumpApp(tester);
    expect(find.textContaining('まだ食材がありません'), findsOneWidget);
  });

  testWidgets('場所で絞り込める', (tester) async {
    await pumpApp(tester, setup: (b) {
      b.seed('牛乳');
      b.seed('アイス', location: StorageLocation.freezer.name);
    });
    expect(find.text('牛乳'), findsOneWidget);
    expect(find.text('アイス'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '冷凍'));
    await tester.pumpAndSettle();
    expect(find.text('牛乳'), findsNothing);
    expect(find.text('アイス'), findsOneWidget);
  });

  testWidgets('フォームから追加すると一覧に出る', (tester) async {
    // フォーム全体が一度に描画されるよう縦長の画面にする
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (backend, _) = await pumpApp(tester);
    await tester.tap(find.text('追加'));
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('save-button'));
    // 名前が空だと保存できない
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('名前を入力してください'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, '名前'), 'ヨーグルト');
    await tester.tap(find.byTooltip('1増やす'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(backend.items.single['name'], 'ヨーグルト');
    expect(backend.items.single['quantity'], 2);
    expect(find.text('ヨーグルト'), findsOneWidget);
    expect(find.text('「ヨーグルト」を追加しました'), findsOneWidget);
  });

  testWidgets('「使った」で数量が減り、0 で消える', (tester) async {
    await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 2));
    expect(find.textContaining('2個'), findsOneWidget);

    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    expect(find.textContaining('1個'), findsWidgets);

    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    expect(find.text('「卵」を使い切りました'), findsOneWidget);
    // 消えた行はしばらく残る（F-035）
    await tester.pump(goneRowHold);
    await tester.pumpAndSettle();
    expect(find.textContaining('まだ食材がありません'), findsOneWidget);
  });

  testWidgets('「使った」は取り消せる（一部・使い切りの両方）', (tester) async {
    final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 2));

    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    expect(backend.items.single['quantity'], 1);
    await tester.tap(find.text('取り消す'));
    await tester.pumpAndSettle();
    expect(backend.items.single['quantity'], 2);
    expect(find.text('「卵」を元に戻しました（2個）'), findsOneWidget);

    // 1 個にしてから使い切る → 取り消すと同じ内容で戻る
    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    expect(backend.items, isEmpty);
    await tester.tap(find.text('取り消す'));
    await tester.pumpAndSettle();
    expect(backend.items.single['name'], '卵');
    expect(backend.items.single['quantity'], 1);
    expect(backend.items.single['unit'], '個');
    expect(find.widgetWithText(ItemTile, '卵'), findsOneWidget);
  });

  group('使い切った行を残す（F-035）', () {
    String inDays(int d) => formatDate(DateTime.now().add(Duration(days: d)));

    testWidgets('同じ場所に二度触れても、次の物を「使った」にしない。触らなくなったら消える', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('豆腐');
        b.seed('ほうれん草');
        b.seed('牛乳');
      });
      final spot = tester.getCenter(findConsume().at(1));
      final milkY = tester.getCenter(find.text('牛乳')).dy;
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(find.text('使い切りました'), findsOneWidget);
      expect(tester.getCenter(find.text('牛乳')).dy, milkY);

      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(backend.items.map((i) => i['name']), ['豆腐', '牛乳']);

      // 触っているあいだは残り、最後に触れてから goneRowHold で消える
      await tester.pump(goneRowHold - const Duration(seconds: 1));
      await tester.tapAt(spot);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('使い切りました'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('使い切りました'), findsNothing);
      expect(tester.getCenter(find.text('牛乳')).dy, lessThan(milkY));
    });

    testWidgets('続けて使い切っても順番どおりに残り、取り消すと元の行だけになる', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('豆腐');
        b.seed('ほうれん草');
        b.seed('牛乳');
      });
      final first = tester.getCenter(findConsume().at(0));
      final second = tester.getCenter(findConsume().at(1));
      final milkY = tester.getCenter(find.text('牛乳')).dy;
      await tester.tapAt(second);
      await tester.pumpAndSettle();
      await tester.tapAt(first);
      await tester.pumpAndSettle();
      expect(backend.items.map((i) => i['name']), ['牛乳']);
      expect(
        tester.getCenter(find.byKey(const ValueKey('gone-1'))).dy,
        lessThan(tester.getCenter(find.byKey(const ValueKey('gone-2'))).dy),
      );
      expect(tester.getCenter(find.text('牛乳')).dy, milkY);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(find.text('豆腐'), findsOneWidget);
      expect(find.text('使い切りました'), findsOneWidget); // ほうれん草の分
    });

    testWidgets('最後の1つを素早く2回押しても1回だけ送り、エラーを出さない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('豆腐'));
      final spot = tester.getCenter(findConsume());
      await tester.tapAt(spot);
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(find.text('「豆腐」を使い切りました'), findsOneWidget);
    });

    testWidgets('通信に失敗したら、行はそのまま残る', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('豆腐'));
      backend.down = true;
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(find.text('使い切りました'), findsNothing);
      expect(findConsume(), findsOneWidget);
      backend.down = false;
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
    });

    testWidgets('場所の絞り込みを変えたら、残した行は出さない', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('豆腐');
        b.seed('アイス', location: StorageLocation.freezer.name);
      });
      await tester.tap(findConsume().first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '冷凍'));
      await tester.pumpAndSettle();
      expect(find.text('使い切りました'), findsNothing);
      expect(find.text('アイス'), findsOneWidget);
    });

    testWidgets('期限が近い最後の物を使い切っても、カードがすぐ消えて一覧がずれることはない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('ほうれん草', expiry: inDays(1));
        b.seed('牛乳', expiry: inDays(10));
      });
      final spot = tester.getCenter(findConsume().first);
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      await tester.tapAt(spot);
      await tester.pumpAndSettle();
      expect(backend.items.single['name'], '牛乳');
      expect(find.byKey(const ValueKey('use-soon')), findsOneWidget);
      await tester.pump(goneRowHold);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('use-soon')), findsNothing);
    });
  });

  group('期限の棚（F-045）', () {
    String inDays(int d) => formatDate(DateTime.now().add(Duration(days: d)));

    testWidgets('期限の近い棚から並び、期限は札で言う', (tester) async {
      tester.view.physicalSize = const Size(375, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpApp(tester, setup: (b) {
        b.seed('ヨーグルト', expiry: inDays(-2));
        b.seed('豚こま切れ', expiry: inDays(0));
        b.seed('ミニトマト', expiry: inDays(3));
        b.seed('卵', expiry: inDays(4));
        b.seed('塩');
      });
      var last = 0.0;
      for (final text in [
        '期限切れ', 'ヨーグルト', '今日まで', '豚こま切れ', '3日以内', 'ミニトマト', '卵', '期限なし', '塩', //
      ]) {
        final y = tester.getCenter(find.text(text)).dy;
        expect(y, greaterThan(last), reason: text);
        last = y;
      }
      expect(find.text('あと4日　1個　冷蔵'), findsOneWidget);
    });

    testWidgets('物がない棚の札は出さない', (tester) async {
      await pumpApp(tester, setup: (b) => b.seed('卵', expiry: inDays(9)));
      expect(find.text('まだ大丈夫'), findsOneWidget);
      for (final tag in ['期限切れ', '今日まで', '3日以内', '期限なし']) {
        expect(find.text(tag), findsNothing);
      }
    });

    testWidgets('文字が2倍でも、名前・数量・場所を切らず、「使った」が押せる（F-039）', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(375, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const name = '国産ミニトマト（房どり）大きいパック';
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed(name, expiry: inDays(3)));
      expect(tester.takeException(), isNull);
      for (final text in [name, 'あと3日　1個　冷蔵']) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(text), matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(paragraph.maxLines, isNull);
      }
      // ボタンは名前の下
      expect(tester.getTopLeft(findConsume()).dy, greaterThan(tester.getBottomLeft(find.text(name)).dy));

      // 使い切った行も同じ高さで残る（F-035）
      final height = tester.getSize(find.byType(ItemTile)).height;
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(GoneTile)).height, height);
      // 残した行でも、名前と案内を切らない
      for (final text in [name, '使い切りました']) {
        final shown = find.descendant(of: find.byType(GoneTile), matching: find.text(text)).last;
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: shown, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: text);
      }
    });

    testWidgets('長い名前でも、使い切った行は同じ高さで残る', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpApp(tester, setup: (b) {
        b.seed('北海道産のとても長い名前の牛乳（低温殺菌・成分無調整）', expiry: inDays(-1));
        b.seed('卵', expiry: inDays(-1));
      });
      expect(tester.takeException(), isNull);
      final eggY = tester.getCenter(find.text('卵')).dy;
      await tester.tap(find.text('捨てた').first);
      await tester.pumpAndSettle();
      expect(find.byType(GoneTile), findsOneWidget);
      expect(tester.getCenter(find.text('卵')).dy, eggY);
    });
  });

  group('早めに使う・献立のヒント（F-006）', () {
    String inDays(int d) => formatDate(DateTime.now().add(Duration(days: d)));

    testWidgets('期限が近い物の名前と献立のヒントが出て、押すと一覧が開く', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('牛乳', expiry: inDays(0));
        b.seed('ほうれん草', expiry: inDays(2), location: StorageLocation.vegetable.name);
        b.seed('卵', expiry: inDays(9));
      });
      // 期限は棚の札で分かるので、献立のヒントだけを1回出す
      expect(find.textContaining('早めに使う：'), findsNothing);
      expect(find.text('献立のヒント：青菜のクリーム煮'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('use-soon')));
      await tester.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('use-soon-sheet'));
      expect(find.descendant(of: sheet, matching: find.text('青菜のクリーム煮')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.text('家にある：ほうれん草・牛乳')), findsOneWidget);
      await tester.ensureVisible(find.text('閉じる'));
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('場所で絞り込んだら、ほかの場所の期限が近い物も上に出す。3品目からは「ほか」', (tester) async {
      await pumpApp(tester, setup: (b) {
        for (final n in ['豆腐', '納豆', 'もやし', 'レタス', 'きゅうり']) {
          b.seed(n, expiry: inDays(1));
        }
      });
      expect(find.textContaining('（明日まで） ほか3品'), findsNothing);
      final chip = find.widgetWithText(ChoiceChip, 'すべて');
      final chipY = tester.getCenter(chip).dy;
      await tester.tap(find.widgetWithText(ChoiceChip, '冷凍'));
      await tester.pumpAndSettle();
      expect(find.textContaining('（明日まで） ほか3品'), findsOneWidget);
      // カードが出ても、続けて押すチップはずれない
      expect(tester.getCenter(chip).dy, chipY);
    });

    testWidgets('絞り込み中に使い切っても、残した行があるあいだはカードの文が変わらない（F-035）', (tester) async {
      await pumpApp(tester, setup: (b) {
        for (final n in ['いか', 'えび', 'かに']) {
          b.seed(n, expiry: inDays(1));
        }
      });
      await tester.tap(find.widgetWithText(ChoiceChip, '冷蔵'));
      await tester.pumpAndSettle();
      const before = '早めに使う：いか（明日まで）・えび（明日まで） ほか1品';
      expect(find.text(before), findsOneWidget);
      await tester.tap(find.text('使った').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gone-1')), findsOneWidget);
      expect(find.text(before), findsOneWidget);
    });

    testWidgets('期限が近い物がない・検索中は出さない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳', expiry: inDays(9)));
      expect(find.byKey(const ValueKey('use-soon')), findsNothing);
      backend.seed('ほうれん草', expiry: inDays(1));
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('use-soon')), findsOneWidget);
      await search(tester, 'ほうれん草');
      expect(find.byKey(const ValueKey('use-soon')), findsNothing);
    });
  });

  group('献立を「作った」（F-006 段階2）', () {
    String inDays(int d) => formatDate(DateTime.now().add(Duration(days: d)));
    Map<String, dynamic>? of(FakeBackend b, String name) => b.items.where((i) => i['name'] == name).firstOrNull;

    /// 鶏もも肉 1パック・卵 10個・玉ねぎ 2個 で「親子丼」の量を選ぶところまで開く
    Future<FakeBackend> openCook(WidgetTester tester, {void Function(FakeBackend)? more}) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('鶏もも肉', expiry: inDays(1), unit: 'パック');
        b.seed('卵', quantity: 10, expiry: inDays(2));
        b.seed('玉ねぎ', quantity: 2, expiry: inDays(9));
        more?.call(b);
      });
      await tester.tap(find.byKey(const ValueKey('use-soon')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cooked-親子丼')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('親子丼に使った量'), findsOneWidget);
      return backend;
    }

    Future<void> record(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('cook-record')));
      // 閉じた直後は、押しても受け流す
      await tester.pump(cookedTapPause);
      await tester.pumpAndSettle();
    }

    testWidgets('使った量を選ぶと、まとめて在庫から減り、まとめて取り消せる', (tester) async {
      final backend = await openCook(tester);
      expect(find.text('1パック → なし'), findsOneWidget);
      expect(find.text('10個 → 9個'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cook-2-4個')));
      await tester.tap(find.byKey(const ValueKey('cook-3-減らさない')));
      await tester.pumpAndSettle();
      expect(find.text('10個 → 6個'), findsOneWidget);
      expect(find.text('2個のまま'), findsOneWidget);
      expect(find.text('2品を減らす'), findsOneWidget);
      // まだ何も減っていない
      expect(of(backend, '卵')!['quantity'], 10);

      await record(tester);
      expect(of(backend, '鶏もも肉'), isNull);
      expect(of(backend, '卵')!['quantity'], 6);
      expect(of(backend, '玉ねぎ')!['quantity'], 2);
      expect(find.text('親子丼：「鶏もも肉」使い切り、「卵」残り 6個'), findsOneWidget);
      // 使い切った行は、下の行がずれないように残す（F-035）
      expect(find.byKey(const ValueKey('gone-1')), findsOneWidget);

      // 取り消すまでのあいだに家族が使った分は戻さない
      of(backend, '卵')!['quantity'] = 5;
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(of(backend, '鶏もも肉')!['quantity'], 1);
      expect(of(backend, '鶏もも肉')!['expiry_date'], inDays(1));
      expect(of(backend, '卵')!['quantity'], 9);
      expect(find.byKey(const ValueKey('gone-1')), findsNothing);
    });

    testWidgets('「作った」を二度押ししても、量を選ぶ画面のまま。戻ると一覧に戻る', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 3, expiry: inDays(1)));
      await tester.tap(find.byKey(const ValueKey('use-soon')));
      await tester.pumpAndSettle();
      final at = tester.getCenter(find.byKey(const ValueKey('cooked-オムレツ')));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('オムレツに使った量'), findsOneWidget);
      expect(find.text('3個 → 2個'), findsOneWidget);
      expect(of(backend, '卵')!['quantity'], 3);

      await tester.tap(find.text('献立のヒントに戻る'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cooked-オムレツ')), findsOneWidget);
    });

    testWidgets('量を選んでいるあいだに家族が使った分は、二重に減らさない', (tester) async {
      final backend = await openCook(tester);
      backend.items.removeWhere((i) => i['name'] == '鶏もも肉');
      of(backend, '卵')!['quantity'] = 3;
      await tester.tap(find.byKey(const ValueKey('cook-2-5個')));
      await tester.pumpAndSettle();
      await record(tester);
      expect(of(backend, '卵'), isNull);
      expect(find.textContaining('「鶏もも肉」はもう在庫になかったので、減らしていません'), findsOneWidget);
      // 取り消しても、本当に減らした3個だけが戻る
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(of(backend, '卵')!['quantity'], 3);
      expect(of(backend, '鶏もも肉'), isNull);
    });

    testWidgets('「○品を減らす」を二度押ししても、下にある関係のない行は減らない', (tester) async {
      final backend = await openCook(tester, more: (b) {
        // ボタンの真下のどこを押しても行の「使った」に当たるように、たくさん並べる
        for (var i = 0; i < 30; i++) {
          b.seed('ラップ$i', quantity: 5, expiry: inDays(20));
        }
      });
      // 返事が早いと、お知らせが先に行を覆ってしまう。本物の通信のように待たせる
      backend.delay = const Duration(milliseconds: 100);
      final rect = tester.getRect(find.byKey(const ValueKey('cook-record')));
      // ボタンの真下にある行の「使った」
      final under = tester
          .widgetList<OutlinedButton>(find.descendant(of: find.byType(ItemTile), matching: find.byType(OutlinedButton)))
          .map((w) => tester.getCenter(find.byWidget(w)))
          .firstWhere(rect.contains);
      await tester.tapAt(under);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(under);
      }
      backend.delay = Duration.zero;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.consumed, ['1', '2', '3']);
      expect(of(backend, '卵')!['quantity'], 9);
      expect(find.text('取り消す'), findsOneWidget);
      // 少したてば、ふつうに押せる
      await tester.pump(cookedTapPause);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('consume-2')));
      await tester.pumpAndSettle();
      expect(of(backend, '卵')!['quantity'], 8);
    });

    for (final (what, message) in [
      ('返事切れ', '返事がなく、「卵」を戻せたか分かりません。一覧で確かめてください。「玉ねぎ」はまだ戻していません'),
      ('拒否', '「卵」を戻せませんでした（断られました）。「玉ねぎ」はまだ戻していません'),
    ]) {
      testWidgets('取り消しの2品目が$whatのとき、戻した物はそのまま、まだの物を知らせる', (tester) async {
        final backend = await openCook(tester);
        await record(tester);
        // 1品目（鶏もも肉）は作り直し、2品目（卵）は数量を戻す
        (what == '拒否' ? backend.refuse : backend.loseReply).add('PATCH /api/items/:id');
        await tester.tap(find.text('取り消す'));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(of(backend, '鶏もも肉')!['quantity'], 1);
        expect(of(backend, '卵')!['quantity'], what == '拒否' ? 9 : 10);
        expect(of(backend, '玉ねぎ')!['quantity'], 1);
        // 一覧は、読み直した本当の数量
        expect(find.widgetWithText(ItemTile, '鶏もも肉'), findsOneWidget);
        expect(find.textContaining(what == '拒否' ? '9個' : '10個'), findsOneWidget);
      });
    }

    testWidgets('全部「減らさない」なら押せない', (tester) async {
      await openCook(tester);
      for (final id in [1, 2, 3]) {
        await tester.tap(find.byKey(ValueKey('cook-$id-減らさない')));
      }
      await tester.pumpAndSettle();
      expect(find.text('使った物を選んでください'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('cook-record'))).onPressed, isNull);
    });

    testWidgets('返事が途中で切れたら、減らせたか分からない物と、まだ減らしていない物を知らせる', (tester) async {
      final backend = await openCook(tester);
      backend.loseReply.add('POST /api/items/:id/consume');
      await record(tester);
      expect(
        find.text('返事がなく、「鶏もも肉」を減らせたか分かりません。一覧で確かめてください。「卵」「玉ねぎ」はまだ減らしていません'),
        findsOneWidget,
      );
      expect(of(backend, '卵')!['quantity'], 10);
      // 読み直した一覧が出ている（鶏もも肉は届いていた）
      expect(find.widgetWithText(ItemTile, '鶏もも肉'), findsNothing);
      expect(find.widgetWithText(ItemTile, '卵'), findsOneWidget);
    });

    testWidgets('途中で断られたら、そこまでに減らした分だけを取り消せる', (tester) async {
      final backend = await openCook(tester);
      backend.refuseConsumeOf = '2';
      await record(tester);
      expect(
        find.text('「鶏もも肉」使い切り。「卵」を減らせませんでした（断られました）。「玉ねぎ」はまだ減らしていません'),
        findsOneWidget,
      );
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(of(backend, '鶏もも肉')!['quantity'], 1);
      expect(of(backend, '卵')!['quantity'], 10);
      expect(of(backend, '玉ねぎ')!['quantity'], 2);
    });

    testWidgets('幅360px・文字2倍でもはみ出さない', (tester) async {
      tester.view.physicalSize = const Size(720, 1400);
      tester.view.devicePixelRatio = 2.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, setup: (b) {
        b.seed('国産若鶏もも肉', expiry: inDays(1), unit: 'パック');
        b.seed('卵', quantity: 10, expiry: inDays(2));
        b.seed('玉ねぎ', quantity: 2, expiry: inDays(9));
      });
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('use-soon')),
        100,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('use-soon')));
      await tester.pumpAndSettle();
      final cooked = find.byKey(const ValueKey('cooked-親子丼'));
      await tester.ensureVisible(cooked);
      await tester.pumpAndSettle();
      await tester.tap(cooked);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('親子丼に使った量'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('cook-record')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('捨てた（F-004）', () {
    String daysFromToday(int d) => formatDate(DateTime.now().add(Duration(days: d)));

    testWidgets('期限切れの行の「捨てた」で在庫から消え、家族の画面に「この30日で捨てた物」が出て、取り消せる',
        (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('牛乳', quantity: 2, expiry: daysFromToday(-2));
        b.seed('卵', expiry: daysFromToday(5));
      });
      // 期限切れの物だけ行に「捨てた」が出る
      expect(find.widgetWithText(OutlinedButton, '捨てた'), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-summary')), findsNothing);
      final eggY = tester.getCenter(find.text('卵')).dy;

      await tester.tap(find.widgetWithText(OutlinedButton, '捨てた'));
      await tester.pumpAndSettle();
      expect(backend.items.map((i) => i['name']), ['卵']);
      expect(backend.discards!.single['name'], '牛乳');
      expect(find.text('「牛乳」を捨てた物に記録しました（2個）'), findsOneWidget);
      expect(tester.getCenter(find.text('卵')).dy, eggY);
      // ホームには出さず、家族の画面で見せる（F-045 段階4②）
      expect(find.byKey(const ValueKey('discard-summary')), findsNothing);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.discards, isEmpty);
      final milk = backend.items.firstWhere((i) => i['name'] == '牛乳');
      expect(milk['quantity'], 2);
      expect(milk['expiry_date'], daysFromToday(-2));
    });

    testWidgets('期限前でも編集画面の「捨てた」で記録できる', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('豆腐', expiry: daysFromToday(1)));
      expect(find.widgetWithText(OutlinedButton, '捨てた'), findsNothing);

      await tester.tap(find.text('豆腐'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('discard-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(backend.discards!.single['name'], '豆腐');

      await tester.tap(find.byTooltip('家族'));
      await tester.pumpAndSettle();
      expect(find.text('この30日で捨てた物：1回（豆腐）'), findsOneWidget);
    });

    testWidgets('数量が2以上なら、いくつ捨てたかを選べて、残りは在庫に残る（④）', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 10, expiry: daysFromToday(5)));
      await tester.tap(find.text('卵'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('discard-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('「卵」をいくつ捨てましたか？'), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-amount-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-amount-6')), findsNothing);
      expect(find.text('全部（10個）'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('discard-amount-2')));
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 8);
      expect(backend.discards!.single['quantity'], 2);
      expect(find.text('「卵」を2個捨てた物に記録しました（残り 8個）'), findsOneWidget);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.discards, isEmpty);
      expect(backend.items.single['quantity'], 10);
    });

    testWidgets('いくつ捨てたかの画面で「キャンセル」なら何もしない', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 3));
      await tester.tap(find.text('卵'));
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('discard-button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(backend.discards, isEmpty);
      expect(backend.items.single['quantity'], 3);
      expect(find.text('食材を編集'), findsOneWidget);
    });

    testWidgets('追加画面には「捨てた」を出さない', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('discard-button')), findsNothing);
    });

    testWidgets('捨てた物の API がない古いサーバーでも一覧は出る', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.discards = null;
        b.seed('牛乳');
      });
      expect(find.text('牛乳'), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-summary')), findsNothing);
    });
  });

  testWidgets('「取り消す」付きのお知らせは、しばらくすると消える（F-022）', (tester) async {
    await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 2));
    await tester.tap(findConsume());
    await tester.pumpAndSettle();
    expect(find.text('取り消す'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('取り消す'), findsNothing);
  });

  testWidgets('検索は読み・カタカナでも当たる（F-021）', (tester) async {
    await pumpApp(tester, setup: (b) {
      b.seed('卵');
      b.seed('牛乳');
    });
    await search(tester, 'たまご');
    expect(find.text('卵'), findsOneWidget);
    expect(find.text('牛乳'), findsNothing);
  });

  group('名前から目安を入れる（F-023）', () {
    void tallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
    }

    Future<FakeBackend> openForm(WidgetTester tester, {QuickAddStore? quickAdd}) async {
      tallView(tester);
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      return backend;
    }

    String unitText(WidgetTester tester) =>
        tester.widget<TextFormField>(find.widgetWithText(TextFormField, '単位')).controller!.text;

    testWidgets('辞書にある名前を打つと、カテゴリ・単位・場所・期限が入り、そのまま追加できる', (tester) async {
      final backend = await openForm(tester);
      expect(find.byKey(const ValueKey('guess-hint')), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.pumpAndSettle();
      expect(find.textContaining('目安：乳製品・1本・冷蔵・1週間後'), findsOneWidget);
      expect(find.text('🥛  乳製品'), findsOneWidget);
      expect(unitText(tester), '本');

      // キーボードの「完了」でそのまま追加（下の「追加」まで行かなくてよい）
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final saved = backend.items.single;
      expect(saved['name'], '牛乳');
      expect(saved['category'], 'dairy');
      expect(saved['unit'], '本');
      expect(saved['location'], 'fridge');
      final now = DateTime.now();
      expect(saved['expiry_date'], formatDate(DateTime(now.year, now.month, now.day + 7)));
      expect(find.text('「牛乳」を追加しました'), findsOneWidget);
    });

    testWidgets('知らない名前では「完了」で追加せず、キーボードを閉じて、名前の下の「追加」で入る（F-044）', (tester) async {
      final backend = await openForm(tester);
      expect(find.byKey(const ValueKey('no-guess-hint')), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '謎の食材');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(find.text('食材を追加'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('目安はありません。いまの内容：1個・冷蔵・期限なし'), findsOneWidget);

      await tester.tap(find.byTooltip('1増やす'));
      await tester.pumpAndSettle();
      expect(find.text('目安はありません。いまの内容：2個・冷蔵・期限なし'), findsOneWidget);
      // キーボードで打っても、いまの内容に出る
      await tester.enterText(find.widgetWithText(TextFormField, '数量'), '3');
      await tester.pump();
      expect(find.text('目安はありません。いまの内容：3個・冷蔵・期限なし'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, '単位'), '房');
      await tester.pump();
      expect(find.text('目安はありません。いまの内容：3房・冷蔵・期限なし'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('guess-add')));
      await tester.pumpAndSettle();
      expect(backend.items.single['name'], '謎の食材');
      expect(backend.items.single['quantity'], 3);
      expect(backend.items.single['unit'], '房');
      expect(backend.items.single['expiry_date'], null);
    });

    testWidgets('自分で変えた項目は、名前を打ち直しても上書きしない', (tester) async {
      await openForm(tester);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'パック'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '卵');
      await tester.pumpAndSettle();
      expect(find.text('🥚  卵'), findsOneWidget); // カテゴリは卵に変わる
      expect(unitText(tester), 'パック'); // 単位は自分で選んだまま

      // 知らない名前にすると、目安で入れた項目だけ元に戻る
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '謎の食材');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guess-hint')), findsNothing);
      expect(find.text('📦  その他'), findsOneWidget);
      expect(find.text('期限なし'), findsOneWidget);
      expect(unitText(tester), 'パック');
    });

    testWidgets('家族の履歴（よく買う物）があれば、辞書より前回の内容を使う', (tester) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      await quickAdd.record(ItemInput(
        name: '牛乳',
        category: 'dairy',
        quantity: 2,
        unit: 'パック',
        location: StorageLocation.fridge,
        expiryDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 10)),
      ));
      await openForm(tester, quickAdd: quickAdd);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.pumpAndSettle();
      expect(find.textContaining('前回と同じ：乳製品・2パック・冷蔵・10日後'), findsOneWidget);
      expect(unitText(tester), 'パック');
    });
    testWidgets('打ち始めると名前の候補が出て、選ぶと目安が入り、その場の「追加」で入る（F-025③）', (tester) async {
      final backend = await openForm(tester);
      expect(find.byKey(const ValueKey('name-options')), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), 'ぎゅ');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('name-option-牛乳')), findsOneWidget);
      expect(find.byKey(const ValueKey('name-option-牛肉')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('name-option-牛乳')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(find.widgetWithText(TextFormField, '名前')).controller!.text,
        '牛乳',
      );
      expect(find.byKey(const ValueKey('name-options')), findsNothing); // 選んだら候補は消える
      expect(find.textContaining('目安：乳製品・1本・冷蔵・1週間後'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('guess-add')));
      await tester.pumpAndSettle();
      expect(backend.items.single['name'], '牛乳');
      expect(backend.items.single['unit'], '本');
      expect(find.text('「牛乳」を追加しました'), findsOneWidget);
    });

    testWidgets('名前の候補は、家族の履歴にある名前を先に出す', (tester) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      await quickAdd.record(const ItemInput(
        name: '低脂肪牛乳',
        category: 'dairy',
        quantity: 1,
        unit: '本',
        location: StorageLocation.fridge,
      ));
      await openForm(tester, quickAdd: quickAdd);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), 'ぎゅう');
      await tester.pumpAndSettle();
      final chips = tester
          .widgetList<ActionChip>(find.descendant(
            of: find.byKey(const ValueKey('name-options')),
            matching: find.byType(ActionChip),
          ))
          .map((c) => (c.key! as ValueKey<String>).value)
          .toList();
      expect(chips.first, 'name-option-低脂肪牛乳');
      expect(chips, contains('name-option-牛乳'));
    });
  });

  group('家にあります（F-029）', () {
    String daysFromToday(int d) => formatDate(DateTime.now().add(Duration(days: d)));

    Future<FakeBackend> openAdd(WidgetTester tester, void Function(FakeBackend) setup) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, setup: setup);
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      return backend;
    }

    testWidgets('追加する名前が家にあれば、期限の近い順に出す（読みやカタカナでも）', (tester) async {
      await openAdd(tester, (b) {
        b.seed('卵', quantity: 4, expiry: daysFromToday(6));
        b.seed('タマゴ', quantity: 2, expiry: daysFromToday(1));
        b.seed('牛乳');
      });
      expect(find.byKey(const ValueKey('in-stock')), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), 'たまご');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('in-stock')), findsOneWidget);
      expect(find.text('家にあります（2件）'), findsOneWidget);
      final rows = tester.widgetList<Padding>(find.byWidgetPredicate(
          (w) => w is Padding && w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('in-stock-') &&
              !'${(w.key as ValueKey).value}'.contains('-finish-') && !'${(w.key as ValueKey).value}'.contains('-discard-')));
      expect(rows.map((r) => (r.key as ValueKey).value), ['in-stock-2', 'in-stock-1']);

      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '納豆');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('in-stock')), findsNothing);
    });

    testWidgets('期限切れの前の分を「捨てた」で記録し、取り消せる。新しい分はそのまま追加できる', (tester) async {
      final backend = await openAdd(tester, (b) => b.seed('牛乳', expiry: daysFromToday(-1)));
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.pumpAndSettle();
      expect(find.text('家にあります'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('in-stock-discard-1')));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(backend.discards!.single['name'], '牛乳');
      expect(find.byKey(const ValueKey('in-stock')), findsNothing);
      expect(find.text('前の「牛乳」を捨てた物に記録しました（1個）'), findsOneWidget);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.discards, isEmpty);
      expect(backend.items.single['name'], '牛乳');
      expect(find.text('家にあります'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('guess-add')));
      await tester.pumpAndSettle();
      expect(backend.items.length, 2);
    });

    testWidgets('前の分を「使い切った」で片付けられる（捨てた物には数えない）', (tester) async {
      final backend = await openAdd(tester, (b) => b.seed('豆腐', quantity: 2, expiry: daysFromToday(2)));
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '豆腐');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('in-stock-finish-1')));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(backend.discards, isEmpty);
      expect(find.text('前の「豆腐」を使い切りました'), findsOneWidget);
      expect(find.byKey(const ValueKey('in-stock')), findsNothing);
    });

    testWidgets('編集画面には出さない', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('牛乳');
        b.seed('牛乳');
      });
      await tester.tap(find.text('牛乳').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('in-stock')), findsNothing);
    });
  });

  group('返事が届かないとき（F-050）', () {
    testWidgets('「使った」が届いて返事だけ切れたら、減ったあとの数量を出し、確かめるように言う', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳', quantity: 3));
      backend.loseReply.add('POST /api/items/:id/consume');
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 2);
      expect(find.textContaining('2個'), findsOneWidget);
      expect(find.textContaining('3個'), findsNothing);
      expect(find.textContaining('記録できたか分かりません'), findsOneWidget);
    });

    testWidgets('最後の1つなら、一覧から消える', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.loseReply.add('POST /api/items/:id/consume');
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(find.byType(ItemTile), findsNothing);
      expect(find.byType(GoneTile), findsNothing);
      expect(find.textContaining('記録できたか分かりません'), findsOneWidget);
    });

    testWidgets('読み直しもできなければ、一覧は残すが「使った」を押せなくし、検索には答え続ける', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳', quantity: 3));
      backend.loseReply.addAll({'POST /api/items/:id/consume', 'GET /api/items'});
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 2);
      expect(find.byKey(const ValueKey('stale-note')), findsOneWidget);
      // もう一度押しても、行を押しても、何も送らない・開かない
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      await tester.tap(find.text('牛乳'));
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 2);
      expect(find.text('食材を編集'), findsNothing);
      await search(tester, 'ぎゅうにゅう');
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-note')), findsOneWidget);
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 2);

      backend.loseReply.clear();
      await tester.tap(find.text('再読み込み'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('stale-note')), findsNothing);
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 1);
    });

    testWidgets('読み直しの返事を待つあいだも「使った」を押せない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳', quantity: 3));
      backend
        ..loseReply.add('POST /api/items/:id/consume')
        ..delayAfterConsume = const Duration(seconds: 3);
      await tester.tap(findConsume());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(findConsume());
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 2);
      expect(find.textContaining('2個'), findsOneWidget);
    });
  });

  group('「開けた」（F-043）', () {
    String day(int n) {
      final d = DateTime.now();
      return formatDate(DateTime(d.year, d.month, d.day + n));
    }

    Future<void> openEdit(WidgetTester tester, String name) async {
      await tester.tap(find.text(name).first);
      await tester.pumpAndSettle();
    }

    final button = find.byKey(const ValueKey('open-button'));

    testWidgets('1本なら、押すだけで期限が開けてからの目安に縮み、取り消せる', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', expiry: day(9)));
      await openEdit(tester, '牛乳');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(backend.items.single['expiry_date'], day(2));
      expect(backend.items.single['quantity'], 1);
      expect(find.textContaining('あと2日'), findsOneWidget);
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items.single['expiry_date'], day(9));
    });

    testWidgets('3本のうち1本だけ開けると、残りの期限は変わらない。取り消すと元の1行に戻る', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', quantity: 3, expiry: day(9)));
      await openEdit(tester, '牛乳');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) (i['quantity'], i['expiry_date'])], [(2, day(9)), (1, day(2))]);
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) (i['quantity'], i['expiry_date'])], [(3, day(9))]);
    });

    testWidgets('全部開けたら1行のまま縮む。「キャンセル」なら何もしない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('ちくわ', unit: '本', quantity: 4));
      await openEdit(tester, 'ちくわ');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(backend.items.single['expiry_date'], isNull);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-all')));
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 4);
      expect(backend.items.single['expiry_date'], day(2));
    });

    testWidgets('開いているあいだに家族が使った分を戻さない', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', quantity: 3, expiry: day(9)));
      await openEdit(tester, '牛乳');
      backend.items.single['quantity'] = 2;
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) i['quantity']], [1, 1]);
    });

    testWidgets('開いているあいだに使い切られていたら、作り直さずに知らせる', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', expiry: day(9)));
      await openEdit(tester, '牛乳');
      backend.items.clear();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('もう在庫にありません'), findsOneWidget);
      expect(backend.items, isEmpty);
    });

    testWidgets('1本だけ分ける途中で断られたら、分けた行を残さない', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', quantity: 3, expiry: day(9)));
      backend.refuse.add('POST /api/items/:id/consume');
      await openEdit(tester, '牛乳');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      expect(backend.items.single['quantity'], 3);
      expect(backend.items.single['expiry_date'], day(9));
      expect(find.text('断られました'), findsOneWidget);
    });

    Future<FakeBackend> openOne(WidgetTester tester, {Set<String> lose = const {}}) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', quantity: 3, expiry: day(9)));
      await openEdit(tester, '牛乳');
      backend.loseReply.addAll(lose);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      return backend;
    }

    for (final op in ['POST /api/items', 'POST /api/items/:id/consume']) {
      testWidgets('1本だけ分ける途中（$op）で返事が切れたら、もう一度押させず、合計を見て直すように言う', (tester) async {
        final backend = await openOne(tester, lose: {op});
        expect([for (final i in backend.items) i['quantity']], op.endsWith('consume') ? [2, 1] : [3, 1]);
        expect(find.textContaining('全部で3本のはずです'), findsOneWidget);
        expect(find.textContaining('もう一度押して'), findsNothing);
      });
    }

    testWidgets('前に開けた1本や、ほかの単位の行があっても、案内する合計は同じ名前・単位の全部', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('牛乳', unit: '本', quantity: 3, expiry: day(9));
        b.seed('牛乳', unit: '本', expiry: day(1));
        b.seed('牛乳', unit: 'パック', quantity: 5, expiry: day(1));
      });
      backend.loseReply.add('POST /api/items/:id/consume');
      await tester.tap(find.textContaining('3本'));
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      expect(find.textContaining('全部で4本のはずです'), findsOneWidget);
      final milk = backend.items.where((i) => i['unit'] == '本').map((i) => i['quantity'] as num);
      expect(milk.reduce((a, b) => a + b), 4);
    });

    testWidgets('取り消すまでに家族が残りを1本使っていたら、その分は戻さない', (tester) async {
      final backend = await openOne(tester);
      backend.items.first['quantity'] = 1;
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) (i['quantity'], i['expiry_date'])], [(2, day(9))]);
    });

    testWidgets('取り消すまでに開けた1本が使い切られていたら、数を変えずに知らせる', (tester) async {
      final backend = await openOne(tester);
      backend.items.removeLast();
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) (i['quantity'], i['expiry_date'])], [(2, day(9))]);
      expect(find.textContaining('取り消しませんでした'), findsOneWidget);
    });

    testWidgets('取り消すまでに残りが使い切られていたら、開けた1本の期限だけ戻す', (tester) async {
      final backend = await openOne(tester);
      backend.items.removeAt(0);
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) (i['quantity'], i['expiry_date'])], [(1, day(9))]);
    });

    testWidgets('取り消す途中で返事が切れても、正しい合計を知らせる', (tester) async {
      final backend = await openOne(tester);
      backend.loseReply.add('PATCH /api/items/:id');
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) i['quantity']], [3, 1]);
      expect(find.textContaining('全部で3本のはずです'), findsOneWidget);
    });

    testWidgets('保存していない変更があるときは、消さずに先に保存するように言う', (tester) async {
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', expiry: day(9)));
      await openEdit(tester, '牛乳');
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '低温殺菌牛乳');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('先に「保存」'), findsOneWidget);
      expect(find.text('低温殺菌牛乳'), findsOneWidget);
      expect(backend.items.single['expiry_date'], day(9));
    });

    testWidgets('目安がない物・追加画面には出さない', (tester) async {
      await pumpApp(tester, setup: (b) => b.seed('りんご', expiry: day(20)));
      await openEdit(tester, 'りんご');
      expect(button, findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.pumpAndSettle();
      expect(button, findsNothing);
    });

    testWidgets('幅360px・文字2倍でも、はみ出さずに押せる', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final (backend, _) =
          await pumpApp(tester, setup: (b) => b.seed('牛乳', unit: '本', quantity: 2, expiry: day(9)));
      await openEdit(tester, '牛乳');
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-one')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(backend.items, hasLength(2));
    });
  });

  group('買い物リスト', () {
    Future<QuickAddStore> history() async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      for (final (name, qty, unit) in [('牛乳', 1.0, '本'), ('卵', 10.0, '個'), ('バター', 1.0, '個')]) {
        await quickAdd.record(ItemInput(
          name: name,
          category: 'other',
          quantity: qty,
          unit: unit,
          location: StorageLocation.fridge,
          expiryDate: today.add(const Duration(days: 7)),
        ));
      }
      return quickAdd;
    }

    testWidgets('切らしている物・残りわずかな物が出て、「買った」で在庫に入り、取り消せる', (tester) async {
      final quickAdd = await history();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.seed('卵', quantity: 2); // 前回 10個 → 残りわずか
        b.seed('バター'); // 前回と同じ 1個 → 足りている
      });
      await tester.tap(find.byTooltip('買い物リスト'));
      await tester.pumpAndSettle();

      expect(find.text('切らしている物（1）'), findsOneWidget);
      expect(find.byKey(const ValueKey('shopping-牛乳')), findsOneWidget);
      expect(find.text('残りわずか（1）'), findsOneWidget);
      expect(find.text('いま 2個（前回 10個）'), findsOneWidget);
      expect(find.byKey(const ValueKey('shopping-バター')), findsNothing);

      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('shopping-牛乳')), matching: find.text('買った')));
      await tester.pumpAndSettle();
      expect(backend.items.where((i) => i['name'] == '牛乳'), hasLength(1));
      expect(find.text('在庫に入れました'), findsOneWidget);
      expect(find.textContaining('「牛乳」を在庫に入れました（1本'), findsOneWidget);

      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('shopping-牛乳')), matching: find.text('取り消す')));
      await tester.pumpAndSettle();
      expect(backend.items.where((i) => i['name'] == '牛乳'), isEmpty);
      expect(find.text('「牛乳」を買い物リストに戻しました'), findsOneWidget);
    });

    testWidgets('前回買ったあとに捨てた物は、捨てた分だけ少なめの量を出し、その量で入る（F-004）', (tester) async {
      final quickAdd = await history(); // 卵は前回 10個
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.discards!.add({
          'id': 'd-egg',
          'name': '卵',
          'quantity': 4,
          'unit': '個',
          'discarded_at': DateTime.now().add(const Duration(minutes: 1)).toUtc().toIso8601String(),
        });
      });
      await tester.tap(find.byTooltip('買い物リスト'));
      await tester.pumpAndSettle();

      final egg = find.byKey(const ValueKey('shopping-卵'));
      expect(find.text('最近 4個捨てた → 6個で足りそう'), findsOneWidget);
      expect(find.byKey(const ValueKey('loss-牛乳')), findsNothing);

      await tester.tap(find.descendant(of: egg, matching: find.text('6個買った')));
      await tester.pumpAndSettle();
      expect(backend.items.singleWhere((i) => i['name'] == '卵')['quantity'], 6);
      expect(find.textContaining('「卵」を在庫に入れました（6個'), findsOneWidget);
      // 次からは 6個が「前回の量」になる
      expect(quickAdd.all.singleWhere((t) => t.name == '卵').quantity, 6);
    });

    testWidgets('履歴がないときは案内を出す', (tester) async {
      await pumpApp(tester, quickAdd: QuickAddStore(MemoryQuickAddStorage()));
      await tester.tap(find.byTooltip('買い物リスト'));
      await tester.pumpAndSettle();
      expect(find.textContaining('まだ履歴がありません'), findsOneWidget);
    });
  });

  group('よく買う物（ワンタップ追加）', () {
    void tallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('履歴がなければ候補は出ず、フォームで追加すると覚える', (tester) async {
      tallView(tester);
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      await pumpApp(tester, quickAdd: quickAdd);
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      expect(find.text('よく買う物'), findsNothing);

      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '牛乳');
      await tester.tap(find.widgetWithText(ActionChip, '1週間後'));
      final save = find.byKey(const ValueKey('save-button'));
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final t = quickAdd.suggestions().single;
      expect(t.name, '牛乳');
      expect(t.expiryDays, 7);

      // 次に追加画面を開くと候補に出る
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      expect(find.text('よく買う物'), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-add-牛乳')), findsOneWidget);
    });

    testWidgets('候補をタップすると前回と同じ内容ですぐ追加、続けて追加でき、取り消せる', (tester) async {
      tallView(tester);
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      await quickAdd.record(ItemInput(
        name: '卵',
        category: 'egg',
        quantity: 10,
        unit: '個',
        location: StorageLocation.fridge,
        expiryDate: today.add(const Duration(days: 14)),
      ));
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();

      final chip = find.byKey(const ValueKey('quick-add-卵'));
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(1));
      expect(backend.items.single['name'], '卵');
      expect(backend.items.single['quantity'], 10);
      expect(backend.items.single['category'], 'egg');
      expect(backend.items.single['expiry_date'],
          formatDate(today.add(const Duration(days: 14))));
      expect(find.textContaining('「卵」を追加しました'), findsOneWidget);
      // フォームは閉じず、もう一度押せる
      expect(find.text('食材を追加'), findsOneWidget);
      expect(quickAdd.suggestions().single.count, 2);

      // 同じ日の2回目は行を増やさず数量を足す（F-011）
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(1));
      expect(backend.items.single['quantity'], 20);
      expect(find.text('卵 ×2'), findsOneWidget);
      expect(find.textContaining('「卵」を10個足しました（合計 20個'), findsOneWidget);

      // 取り消すと足す前の数量に戻る
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(1));
      expect(backend.items.single['quantity'], 10);
      expect(find.text('「卵」の追加を取り消しました'), findsOneWidget);
      expect(quickAdd.suggestions().single.count, 2);
    });

    Future<QuickAddStore> milkHistory({int days = 7, String location = 'fridge'}) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      await quickAdd.record(ItemInput(
        name: '牛乳',
        category: 'dairy',
        quantity: 1,
        unit: '本',
        location: StorageLocation.fromJson(location),
        expiryDate: DateTime(now.year, now.month, now.day).add(Duration(days: days)),
      ));
      return quickAdd;
    }

    testWidgets('ホームの候補から1タップで追加でき、取り消すと行が消える', (tester) async {
      final quickAdd = await milkHistory();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      expect(find.byKey(const ValueKey('home-quick-add')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('quick-add-牛乳')));
      await tester.pumpAndSettle();
      expect(backend.items.single['name'], '牛乳');
      expect(find.textContaining('「牛乳」を追加しました（1本'), findsOneWidget);
      // 一覧にも出る
      expect(find.widgetWithText(ItemTile, '牛乳'), findsOneWidget);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
    });

    testWidgets('期限や場所が違う在庫には足さず、新しい行にする', (tester) async {
      final quickAdd = await milkHistory();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.seed('牛乳'); // 期限なし・単位「個」
      });
      await tester.tap(find.byKey(const ValueKey('quick-add-牛乳')));
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(2));
      expect(backend.patchCount, 0);
    });

    testWidgets('検索中はホームに候補を出さない', (tester) async {
      final quickAdd = await milkHistory();
      await pumpApp(tester, quickAdd: quickAdd);
      await search(tester, '卵');
      expect(find.byKey(const ValueKey('home-quick-add')), findsNothing);
      await tester.tap(find.byTooltip('検索を消す'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-quick-add')), findsOneWidget);
    });

    testWidgets('長押しで候補から外せて、元に戻せる', (tester) async {
      final quickAdd = await milkHistory();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await tester.longPress(find.byKey(const ValueKey('quick-add-牛乳')));
      await tester.pumpAndSettle();
      expect(find.text('「牛乳」を候補から外しますか？'), findsOneWidget);
      await tester.tap(find.text('外す'));
      await tester.pumpAndSettle();
      expect(quickAdd.suggestions(), isEmpty);
      expect(find.byKey(const ValueKey('home-quick-add')), findsNothing);
      expect(backend.items, isEmpty);

      await tester.tap(find.text('元に戻す'));
      await tester.pumpAndSettle();
      expect(quickAdd.suggestions().single.name, '牛乳');
      expect(find.byKey(const ValueKey('quick-add-牛乳')), findsOneWidget);
    });
  });

  group('検索をいつも上に・「追加」を下の帯に（F-045）', () {
    testWidgets('一覧を下まで送っても検索欄と「追加」が残り、「追加」は最後の行の「使った」に重ならない', (tester) async {
      await pumpApp(tester, setup: (b) {
        for (var i = 0; i < 20; i++) {
          b.seed('食材${i.toString().padLeft(2, '0')}');
        }
      });
      await tester.fling(find.byType(CustomScrollView), const Offset(0, -5000), 5000);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-search')).hitTestable(), findsOneWidget);
      final add = tester.getRect(find.byKey(const ValueKey('home-add')));
      expect(tester.getRect(findConsume().last).bottom, lessThan(add.top));

      // 下まで送ったまま検索しても、答えが見える
      await search(tester, '食材03');
      expect(find.text('家にあります').hitTestable(), findsOneWidget);
    });

    testWidgets('電波が悪くて読み直しが終わらなくても、読み込んである在庫で先に答える', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.delay = const Duration(seconds: 5);
      await tester.enterText(find.byKey(const ValueKey('home-search')), 'ぎゅうにゅう');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.text('家にあります'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('家にあります'), findsOneWidget);
    });

    testWidgets('検索して家にない名前は、下の「追加」からでも入った状態で開く', (tester) async {
      await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      await search(tester, 'とうふ');
      await tester.tap(find.byKey(const ValueKey('home-add')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextFormField>(find.widgetWithText(TextFormField, '名前'));
      expect(field.controller!.text, 'とうふ');
    });

    testWidgets('下の帯の物を押しても並びが変わらず、続けて触れても隣の物は入らない（F-048）', (tester) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      for (final name in ['卵', '食パン', '納豆', '牛乳']) {
        await quickAdd.record(ItemInput(
          name: name,
          category: 'other',
          quantity: 1,
          unit: '個',
          location: StorageLocation.fridge,
        ));
      }
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      final target = quickAdd.suggestions()[2].name;
      final at = tester.getCenter(find.byKey(ValueKey('quick-add-$target')));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(quickAdd.suggestions().first.name, target);
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(backend.items.map((i) => i['name']).toSet(), {target});
    });

    testWidgets('お知らせが出たまま編集画面を開いても、いちばん下の「捨てた」が隠れない（F-040）', (tester) async {
      await pumpApp(tester, setup: (b) => b.seed('牛乳', quantity: 3));
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      await tester.tap(find.text('牛乳'));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(ListView), const Offset(0, -3000), 3000);
      await tester.pumpAndSettle();
      expect(find.text('取り消す'), findsOneWidget);
      expect(find.byKey(const ValueKey('discard-button')).hitTestable(), findsOneWidget);
    });

    testWidgets('検索中に最後の1つを使い切っても、行を残しているあいだは答えも変えず、下がずれない（F-038）', (tester) async {
      await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      await search(tester, '牛乳');
      final before = tester.getTopLeft(find.byType(ItemTile));
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(const ValueKey('gone-1'))), before);
      expect(find.byKey(const ValueKey('stock-check-register')), findsNothing);
      await tester.pump(goneRowHold);
      await tester.pumpAndSettle();
      expect(find.text('家にありません'), findsOneWidget);
    });

    testWidgets('「取り消す」が時間で消えた直後の同じ場所のタップは、下の行に届かない（F-047）', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        for (var i = 0; i < 20; i++) {
          b.seed('食材${i.toString().padLeft(2, '0')}', quantity: 5);
        }
      });
      await tester.tap(findConsume().first);
      await tester.pumpAndSettle();
      final undo = tester.getCenter(find.text('取り消す'));
      num total() => backend.items.fold<num>(0, (sum, i) => sum + (i['quantity'] as num));
      expect(total(), 99);
      // 消え始めるまで待ち、消える動きの途中と、消えたあとに同じ場所を押す
      final guard = find.byKey(const ValueKey('snack-guard'));
      for (var i = 0; i < 1000 && guard.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(guard, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('取り消す'), findsOneWidget); // まだ消える動きの途中
      await tester.tapAt(undo);
      for (var i = 0; i < 9; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(undo);
      }
      expect(find.text('取り消す'), findsNothing);
      // 少したてば、ふつうに押せる
      await tester.pump(snackGuardDuration);
      expect(guard, findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('食材を編集'), findsNothing);
      expect(total(), 99);
    });

    testWidgets('圏外で検索しても、読み込んである在庫で答え続け、いつの内容かを知らせる。つながれば消える', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.down = true;
      await search(tester, '牛乳');
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.byType(ItemTile), findsOneWidget);
      expect(find.textContaining('最新ではないかもしれません'), findsOneWidget);
      await search(tester, '卵');
      expect(find.text('家にありません'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-note')), findsOneWidget);

      // つながらないまま押しても、答えは残る
      await tester.tap(find.text('再読み込み'));
      await tester.pumpAndSettle();
      expect(find.text('家にありません'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-note')), findsOneWidget);

      backend.down = false;
      backend.seed('卵');
      await tester.tap(find.text('再読み込み'));
      await tester.pumpAndSettle();
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-note')), findsNothing);
    });

    testWidgets('中身が同じでも、次の自動の読み直しがつながれば知らせを消す', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.down = true;
      await search(tester, '牛乳');
      expect(find.byKey(const ValueKey('stale-note')), findsOneWidget);
      backend.down = false;
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('stale-note')), findsNothing);
    });

    testWidgets('一度も読み込めていないときと、在庫を変えたあとに読めないときは、今までどおりエラーを出す', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.seed('牛乳', quantity: 3);
        b.down = true;
      });
      await search(tester, '牛乳');
      expect(find.text('サーバーにつながりません'), findsOneWidget);
      expect(find.text('家にありません'), findsNothing);

      backend.down = false;
      await tester.tap(find.text('再読み込み'));
      await tester.pumpAndSettle();
      expect(find.text('家にあります'), findsOneWidget);
      // 「使った」は届いたのに読み直せないとき、変える前の数量を出さない（二重に押さないように）
      backend.downAfterConsume = true;
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(find.byType(ItemTile), findsNothing);
      await search(tester, 'ぎゅうにゅう');
      expect(find.byType(ItemTile), findsNothing);
      expect(find.text('サーバーにつながりません'), findsOneWidget);
    });

    testWidgets('エラーのあとに検索を変えたら、返事を待つあいだに前の検索の答えを出さない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 3));
      await search(tester, '卵');
      backend.downAfterConsume = true;
      await tester.tap(findConsume());
      await tester.pumpAndSettle();
      expect(find.text('サーバーにつながりません'), findsOneWidget);

      backend
        ..down = false
        ..downAfterConsume = false
        ..delay = const Duration(seconds: 3);
      await tester.enterText(find.byKey(const ValueKey('home-search')), 'とうふ');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      // 返事を待っている途中
      expect(find.byKey(const ValueKey('stock-check')), findsNothing);
      expect(find.byType(ItemTile), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('家にありません'), findsOneWidget);
    });

    for (final (how, act) in <(String, Future<void> Function(WidgetTester))>[
      ('検索', (t) => t.enterText(find.byKey(const ValueKey('home-search')), 'ぎゅうにゅう')),
      ('場所の絞り込み', (t) => t.tap(find.widgetWithText(ChoiceChip, '冷蔵'))),
    ]) {
      testWidgets('「使った」のあとの読み直しの途中に$howをして、どちらも失敗したら、変える前の数量を残さない', (tester) async {
        final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳', quantity: 3));
        // 「使った」は届き、そのあとの読み直しの返事が遅れている
        backend.delayAfterConsume = const Duration(seconds: 3);
        await tester.tap(findConsume());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(backend.items.single['quantity'], 2);
        // 読み直しているだけなら、一覧は出したまま（ちらつかない）
        expect(find.byType(ItemTile), findsOneWidget);

        backend.down = true;
        await act(tester);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.byType(ItemTile), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        expect(find.byType(ItemTile), findsNothing);
        expect(find.byKey(const ValueKey('stale-note')), findsNothing);
        expect(find.text('サーバーにつながりません'), findsOneWidget);

        // 「再読み込み」の途中の検索でも同じ
        await tester.tap(find.text('再読み込み'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ItemTile), findsNothing);
        await tester.enterText(find.byKey(const ValueKey('home-search')), '牛乳');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.byType(ItemTile), findsNothing);
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        expect(find.byType(ItemTile), findsNothing);

        backend
          ..down = false
          ..delay = Duration.zero;
        await tester.tap(find.text('再読み込み'));
        await tester.pumpAndSettle();
        expect(find.text('牛乳 2個（冷蔵）'), findsOneWidget);
        expect(find.byType(ItemTile), findsOneWidget);
      });
    }

    testWidgets('検索したときに家族から外れていたら（401）、一覧を残さず最初の画面に戻る', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.tokens.clear();
      await search(tester, '牛乳');
      expect(find.text('家にあります'), findsNothing);
      expect(find.text('家族を作る'), findsWidgets);
    });

    testWidgets('最初の読み込みが終わる前に検索しても、読み込み中と分かる', (tester) async {
      final backend = FakeBackend()
        ..seed('牛乳')
        ..tokens.add('existing')
        ..delay = const Duration(seconds: 3);
      final api = ApiClient(baseUrl: 'http://test', client: backend.client)..token = 'existing';
      final session = SessionStore(api, MemoryTokenStorage('existing'));
      await tester.pumpWidget(MaterialApp(home: HomeScreen(store: InventoryStore(api), session: session)));
      await tester.enterText(find.byKey(const ValueKey('home-search')), '牛乳');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('家にあります'), findsOneWidget);
    });

    testWidgets('幅360px・文字2倍・暗い画面でも、検索の答えと下の帯がはみ出さない', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      for (final name in ['牛乳', '食パン', '納豆']) {
        await quickAdd.record(ItemInput(
          name: name,
          category: 'other',
          quantity: 1,
          unit: 'パック',
          location: StorageLocation.fridge,
        ));
      }
      await pumpApp(tester, quickAdd: quickAdd);
      expect(find.byKey(const ValueKey('home-add')).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('home-quick-add')), findsOneWidget);
      await search(tester, '納豆');
      expect(find.text('家にありません'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('店で「家にある？」（F-030）', () {
    String inDays(int d) {
      final now = DateTime.now();
      return formatDate(DateTime(now.year, now.month, now.day).add(Duration(days: d)));
    }

    Future<QuickAddStore> eggHistory() async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      await quickAdd.record(ItemInput(
        name: '卵',
        category: 'egg',
        quantity: 10,
        unit: '個',
        location: StorageLocation.fridge,
        expiryDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 14)),
      ));
      return quickAdd;
    }

    testWidgets('家にあれば、件数・合計・いちばん近い期限を出す（読みでも）', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('卵', quantity: 4, expiry: inDays(2));
        b.seed('タマゴ', quantity: 6, expiry: inDays(10), location: 'vegetable');
      });
      await search(tester, 'たまご');
      expect(find.byKey(const ValueKey('stock-check')), findsOneWidget);
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.text('2件'), findsOneWidget);
      expect(find.text('いちばん近い期限はあと2日（卵）'), findsOneWidget);
    });

    testWidgets('同じ名前なら合計を出し、場所で絞り込んで見えない物があれば知らせる', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('卵', quantity: 4, expiry: inDays(2), location: 'freezer');
        b.seed('卵', quantity: 6, expiry: inDays(10));
      });
      await tester.tap(find.widgetWithText(ChoiceChip, '冷蔵'));
      await tester.pumpAndSettle();
      await search(tester, '卵');
      expect(find.text('卵 2件・計 10個'), findsOneWidget);
      expect(find.text('いちばん近い期限はあと2日'), findsOneWidget);
      expect(find.textContaining('ほかの場所の1件は下に出ていません'), findsOneWidget);

      await tester.tap(find.text('すべての場所で見る'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ItemTile, '卵'), findsNWidgets(2));
      expect(find.textContaining('下に出ていません'), findsNothing);
    });

    testWidgets('絞り込んだ場所に無くても「条件に合う食材はありません」と言わない', (tester) async {
      await pumpApp(tester, setup: (b) {
        b.seed('アイス', location: 'freezer');
      });
      await tester.tap(find.widgetWithText(ChoiceChip, '冷蔵'));
      await tester.pumpAndSettle();
      await search(tester, 'アイス');
      expect(find.textContaining('条件に合う食材はありません'), findsNothing);
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.text('アイス 1個（冷凍）'), findsOneWidget);
    });

    testWidgets('家になければはっきり言い、前回の内容で「買った」を押せて、取り消せる', (tester) async {
      final quickAdd = await eggHistory();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.seed('牛乳');
      });
      await search(tester, 'たまご');
      expect(find.text('家にありません'), findsOneWidget);
      expect(find.textContaining('卵：前回 10個'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('stock-check-buy')));
      await tester.pumpAndSettle();
      expect(backend.items.where((i) => i['name'] == '卵').single['quantity'], 10);
      expect(find.textContaining('「卵」を在庫に入れました（10個'), findsOneWidget);
      // 入れたあとは「家にあります」に変わる
      expect(find.text('家にあります'), findsOneWidget);
      expect(find.text('卵 10個（冷蔵）'), findsOneWidget);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items.where((i) => i['name'] == '卵'), isEmpty);
    });

    testWidgets('履歴がなければ、名前を入れた追加画面を開ける', (tester) async {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await pumpApp(tester, quickAdd: QuickAddStore(MemoryQuickAddStorage()));
      await search(tester, '牛乳');
      expect(find.text('家にありません'), findsOneWidget);
      expect(find.text('「牛乳」を追加する'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stock-check-register')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextFormField>(find.widgetWithText(TextFormField, '名前'));
      expect(field.controller!.text, '牛乳');
      // 目安（F-023）も入っている
      expect(find.textContaining('目安：'), findsOneWidget);
    });

    testWidgets('ワンタップで入れたとき、期限の違う前の分が家にあれば知らせる（F-030①）', (tester) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      await quickAdd.record(ItemInput(
        name: '牛乳',
        category: 'dairy',
        quantity: 1,
        unit: '個',
        location: StorageLocation.fridge,
        expiryDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 7)),
      ));
      await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.seed('ぎゅうにゅう', expiry: inDays(-2));
      });
      await tester.tap(find.byKey(const ValueKey('quick-add-牛乳')));
      await tester.pumpAndSettle();
      expect(find.textContaining('家に前の分 1個（2日超過）もあります'), findsOneWidget);
    });

    testWidgets('「買った」を素早く2回押しても1回分だけ入る', (tester) async {
      final quickAdd = await eggHistory();
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await search(tester, '卵');
      final buy = find.byKey(const ValueKey('stock-check-buy'));
      await tester.tap(buy);
      await tester.tap(buy, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(backend.items.where((i) => i['name'] == '卵'), hasLength(1));
      expect(backend.items.single['quantity'], 10);
      expect(quickAdd.find('卵')!.count, 2);
    });

    testWidgets('買い物リストの「買った」でも、期限の違う前の分を知らせる（F-030①）', (tester) async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final now = DateTime.now();
      await quickAdd.record(ItemInput(
        name: '牛乳',
        category: 'dairy',
        quantity: 4,
        unit: '個',
        location: StorageLocation.fridge,
        expiryDate: DateTime(now.year, now.month, now.day).add(const Duration(days: 7)),
      ));
      await pumpApp(tester, quickAdd: quickAdd, setup: (b) {
        b.seed('牛乳', expiry: inDays(-1)); // 前回 4個 → 残りわずか
      });
      await tester.tap(find.byTooltip('買い物リスト'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('shopping-牛乳')), matching: find.text('買った')));
      await tester.pumpAndSettle();
      expect(find.textContaining('「牛乳」を在庫に入れました'), findsOneWidget);
      expect(find.textContaining('家に前の分 1個（1日超過）もあります'), findsOneWidget);
    });
  });

  group('まとめて追加（F-034）', () {
    void tallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
    }

    Future<void> openBulk(WidgetTester tester) async {
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-bulk-add')));
      await tester.pumpAndSettle();
    }

    testWidgets('名前を並べると1品ずつの中身が出て、外した物以外を一度に追加し、まとめて取り消せる', (tester) async {
      tallView(tester);
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await openBulk(tester);
      expect(find.text('追加する物を入れてください'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '牛乳、卵 10個\n豆腐 謎の食材');
      await tester.pumpAndSettle();
      expect(find.text('4品を追加'), findsOneWidget);
      expect(find.textContaining('目安：卵・10個・冷蔵・2週間後'), findsOneWidget);
      expect(find.textContaining('目安なし：その他・1個'), findsOneWidget);

      // 謎の食材は外す
      await tester.tap(find.byKey(const ValueKey('bulk-row-謎の食材')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();

      expect([for (final i in backend.items) i['name']], ['牛乳', '卵', '豆腐']);
      expect(backend.items[1]['quantity'], 10);
      expect(backend.items[1]['category'], 'egg');
      // 追加画面も閉じてホームに戻り、一覧に出る
      expect(find.text('食材を追加'), findsNothing);
      expect(find.textContaining('3品を追加しました（牛乳・卵・豆腐）'), findsOneWidget);
      expect(find.text('豆腐'), findsWidgets);
      // 次からは「よく買う物」に出る
      expect(quickAdd.find('卵')?.quantity, 10);

      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(quickAdd.all, isEmpty);
      expect(find.text('まとめて追加した3品を取り消しました'), findsOneWidget);
    });

    testWidgets('同じ在庫があれば数量を足し、家にある前の分を知らせる。取り消すと元の数量', (tester) async {
      tallView(tester);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.items.add({
          'id': 'egg1',
          'name': '卵',
          'category': 'egg',
          'quantity': 4,
          'unit': '個',
          'location': 'fridge',
          'expiry_date': formatDate(today.add(const Duration(days: 14))),
          'note': null,
        });
      });
      await openBulk(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), 'たまご 6個');
      await tester.pumpAndSettle();
      expect(find.textContaining('家に前の分 4個'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      // 名前が違う（たまご）ので行は別。同じ名前・単位・場所・期限なら足す
      expect(backend.items, hasLength(2));

      await openBulk(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '卵 6個');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      expect(backend.items.firstWhere((i) => i['id'] == 'egg1')['quantity'], 10);
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items.firstWhere((i) => i['id'] == 'egg1')['quantity'], 4);
    });

    testWidgets('途中で失敗したら、入った分を知らせて取り消せ、残りは数量・単位ごと欄に残す（確認役の指摘）', (tester) async {
      tallView(tester);
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      final (backend, _) = await pumpApp(tester, quickAdd: quickAdd);
      await openBulk(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '牛乳\n卵 10個');
      await tester.pumpAndSettle();
      // 1品目を入れたあとにサーバーが落ちる
      backend.downAfterCreates = 1;
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      expect([for (final i in backend.items) i['name']], ['牛乳']);
      expect(find.textContaining('1品は追加しました（牛乳）'), findsOneWidget);
      // 入った分は「よく買う物」にも覚える
      expect(quickAdd.find('牛乳'), isNotNull);
      // 残りは数量ごと欄に残る（再送で1個にならない）
      expect(find.text('1品を追加'), findsOneWidget);
      expect(find.textContaining('目安：卵・10個'), findsOneWidget);
      expect(find.byKey(const ValueKey('bulk-row-牛乳')), findsNothing);

      // 入った分を取り消せる
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(quickAdd.find('牛乳'), isNull);
      expect(find.text('追加した1品を取り消しました'), findsOneWidget);

      // サーバーが戻れば、残りを10個で入れられる
      backend.downAfterCreates = null;
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      expect(backend.items.single['name'], '卵');
      expect(backend.items.single['quantity'], 10);
    });

    testWidgets('新しい行と数量を足した行がまざっても、取り消すとどちらも元に戻る', (tester) async {
      tallView(tester);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final (backend, _) = await pumpApp(tester, setup: (b) {
        b.items.add({
          'id': 'egg1',
          'name': '卵',
          'category': 'egg',
          'quantity': 4,
          'unit': '個',
          'location': 'fridge',
          'expiry_date': formatDate(today.add(const Duration(days: 14))),
          'note': null,
        });
      });
      await openBulk(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '牛乳、卵 6個、豆腐');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(3));
      expect(backend.items.firstWhere((i) => i['id'] == 'egg1')['quantity'], 10);
      await tester.tap(find.text('取り消す'));
      await tester.pumpAndSettle();
      expect(backend.items.single['id'], 'egg1');
      expect(backend.items.single['quantity'], 4);
    });

    testWidgets('同じ名前で単位が違う2品は別の行になり、片方だけ外せる', (tester) async {
      tallView(tester);
      final (backend, _) = await pumpApp(tester);
      await openBulk(tester);
      await tester.enterText(find.byKey(const ValueKey('bulk-text')), '牛乳、牛乳 1L');
      await tester.pumpAndSettle();
      expect(find.text('2品を追加'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bulk-row-牛乳-L')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bulk-save')));
      await tester.pumpAndSettle();
      expect(backend.items.single['unit'], '本');
    });
  });

  group('家族の変更がすぐ届く（F-033）', () {
    testWidgets('ほかの端末で足した物が、操作しなくても一定時間ごとに出る', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      expect(find.text('コーラ'), findsNothing);

      backend.seed('コーラ'); // 家族の別の端末が足した
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.text('コーラ'), findsOneWidget);
      // 読み込み中の帯は出さない（一覧はそのまま）
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('画面に触れた直後は一定時間ごとの読み直しを待つ（押そうとした行を動かさない）', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.seed('コーラ');
      await tester.pump(familySyncInterval - const Duration(seconds: 2));
      await tester.tapAt(tester.getCenter(find.byType(AppBar)));
      final before = backend.itemsFetches;
      // ここで一定時間になるが、触れて2秒なので読まない
      await tester.pump(const Duration(seconds: 2));
      expect(backend.itemsFetches, before);
      expect(find.text('コーラ'), findsNothing);

      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.text('コーラ'), findsOneWidget);
    });

    testWidgets('アプリ（Safari のタブ）に戻ったときに読み直す',(tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      // 裏にいるあいだは一定時間たっても読まない
      final before = backend.itemsFetches;
      await tester.pump(familySyncInterval);
      expect(backend.itemsFetches, before);

      backend.items.clear(); // 家族が使い切った
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('牛乳'), findsNothing);
      expect(find.textContaining('まだ食材がありません'), findsOneWidget);
    });

    testWidgets('家族画面から戻ったときに読み直し、開いているあいだは読まない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      await tester.tap(find.byTooltip('家族'));
      await tester.pumpAndSettle();
      backend.seed('納豆');
      final before = backend.itemsFetches;
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(backend.itemsFetches, before);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('納豆'), findsOneWidget);
    });

    testWidgets('読み直しに失敗しても、出ている一覧を消さずエラーも出さない', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('牛乳'));
      backend.down = true;
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.text('牛乳'), findsOneWidget);
      expect(find.text('再読み込み'), findsNothing);

      // つながったら次の機会に届く
      backend.down = false;
      backend.seed('豆腐');
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.text('豆腐'), findsOneWidget);
    });

    testWidgets('検索中でも、家族が使い切った物は「家にありません」に変わる', (tester) async {
      final (backend, _) = await pumpApp(tester, setup: (b) => b.seed('卵', quantity: 2));
      await search(tester, 'たまご');
      expect(find.textContaining('家にあります'), findsOneWidget);

      backend.items.clear();
      await tester.pump(familySyncInterval);
      await tester.pumpAndSettle();
      expect(find.textContaining('家にありません'), findsOneWidget);
    });
  });

  group('大きい文字で、どの画面も切れない（F-042）', () {
    /// 画面にある文字が、省略（…）や枠からのはみ出しで切れていないか
    void expectNothingCut(WidgetTester tester, String where) {
      expect(tester.takeException(), isNull, reason: where);
      for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
        final text = p.text.toPlainText();
        expect(p.didExceedMaxLines, isFalse, reason: '$where「$text」が省略されている');
        if (!p.softWrap) {
          expect(p.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(p.size.width + 0.5),
              reason: '$where「$text」が枠からはみ出している');
        }
      }
    }

    Future<QuickAddStore> history() async {
      final quickAdd = QuickAddStore(MemoryQuickAddStorage());
      for (final (name, qty, unit) in [('ヨーグルト', 4.0, '個'), ('納豆', 3.0, 'パック')]) {
        await quickAdd.record(ItemInput(
          name: name,
          category: 'other',
          quantity: qty,
          unit: unit,
          location: StorageLocation.fridge,
        ));
      }
      return quickAdd;
    }

    // 標準・ふつうの設定でいちばん大きい字（23px）・2倍（index.html の上限）
    for (final scale in [1.0, 23 / 17, 2.0]) {
      for (final width in [360.0, 375.0]) {
        testWidgets('文字 ${scale.toStringAsFixed(2)}倍・幅 ${width.toInt()}px', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          tester.view.physicalSize = Size(width, 2400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          addTearDown(tester.view.reset);
          await pumpApp(tester, quickAdd: await history(), setup: (b) => b.seed('牛乳'));
          expectNothingCut(tester, 'ホーム');

          await tester.tap(find.byTooltip('買い物リスト'));
          await tester.pumpAndSettle();
          expect(find.text('コピー').hitTestable(), findsOneWidget);
          expectNothingCut(tester, '買い物リスト');
          await tester.tap(find.byType(BackButtonIcon));
          await tester.pumpAndSettle();

          await tester.tap(find.byTooltip('家族'));
          await tester.pumpAndSettle();
          expectNothingCut(tester, '家族');
          await tester.tap(find.byType(BackButtonIcon));
          await tester.pumpAndSettle();

          await tester.tap(find.text('牛乳'));
          await tester.pumpAndSettle();
          expectNothingCut(tester, '編集');
          await tester.tap(find.byIcon(Icons.event));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          // 「31」のような2けたの日が、折り返して「3」に見えない。
          // 上の見出しは見ない（テスト用の字は数字も全角の幅なので、標準の大きさでも省略になる）
          for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
            final text = p.text.toPlainText();
            if (!RegExp(r'^\d{1,2}$').hasMatch(text)) continue;
            // テスト用の字は数字も全角の幅。実際の数字は、広く見ても全角の 0.6 倍
            expect(p.getMaxIntrinsicWidth(double.infinity) * 0.6, lessThanOrEqualTo(p.size.width),
                reason: 'カレンダーの「$text」が折り返している');
          }
          await tester.tap(find.text('キャンセル'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(BackButtonIcon));
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const ValueKey('home-add')));
          await tester.pumpAndSettle();
          expectNothingCut(tester, '追加');
          await tester.tap(find.byKey(const ValueKey('open-bulk-add')));
          await tester.pumpAndSettle();
          expectNothingCut(tester, 'まとめて追加');
          await tester.enterText(find.byKey(const ValueKey('bulk-text')), '牛乳、卵 10個');
          await tester.pumpAndSettle();
          expectNothingCut(tester, 'まとめて追加（2品）');
        });
      }
    }

    testWidgets('2倍でも、場所に「野菜室」を選んで追加できる', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.view.physicalSize = const Size(375, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester);
      await tester.tap(find.byKey(const ValueKey('home-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '名前'), '白菜');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('location-vegetable')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('location-freezer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('location-vegetable')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-button')));
      await tester.pumpAndSettle();
      expect(backend.items.single['location'], 'vegetable');
    });

    testWidgets('2倍の買い物リストで「買った」を押しても、下の行がずれない', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.view.physicalSize = const Size(375, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final (backend, _) = await pumpApp(tester, quickAdd: await history());
      await tester.tap(find.byTooltip('買い物リスト'));
      await tester.pumpAndSettle();
      final rows = find.byWidgetPredicate((w) => w is ListTile && '${w.key}'.contains('shopping-'));
      expect(rows, findsNWidgets(2));
      // 「買った」は名前の下（横に並べると、名前と量が細切れになる。F-057）
      final name = find.descendant(of: rows.at(0), matching: find.textContaining(RegExp(r'^(ヨーグルト|納豆)$')));
      final buy = find.descendant(of: rows.at(0), matching: find.widgetWithText(FilledButton, '買った'));
      expect(tester.getTopLeft(buy).dy, greaterThanOrEqualTo(tester.getBottomLeft(name).dy));
      final below = tester.getTopLeft(rows.at(1));
      await tester.tap(find.descendant(of: rows.at(0), matching: find.text('買った')));
      await tester.pumpAndSettle();
      expect(backend.items, hasLength(1));
      expect(find.text('在庫に入れました'), findsOneWidget);
      expect(tester.getTopLeft(rows.at(1)), below);
      await tester.tap(find.descendant(of: rows.at(0), matching: find.text('取り消す')));
      await tester.pumpAndSettle();
      expect(backend.items, isEmpty);
      expect(tester.getTopLeft(rows.at(1)), below);
    });
  });
}
