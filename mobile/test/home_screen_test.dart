import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/api/api_client.dart';
import 'package:fridgestock/main.dart';
import 'package:fridgestock/models/item.dart';
import 'package:fridgestock/state/inventory_store.dart';
import 'package:fridgestock/state/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// メモリ上で backend の動きを真似るフェイク
class FakeBackend {
  final items = <Map<String, dynamic>>[];
  int _seq = 0;

  /// 有効なトークン（家族参加済みの端末）
  final tokens = <String>{};
  String inviteCode = 'ABCD-EFGH';
  String householdName = 'テスト家';

  MockClient get client => MockClient((req) async {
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
          final loc = req.url.queryParameters['location'];
          return _json(items.where((i) => loc == null || i['location'] == loc).toList());
        }
        if (req.method == 'GET' && path == '/api/summary') {
          return _json({'total': items.length, 'expired': 0, 'expiring_soon': 0, 'by_location': []});
        }
        if (req.method == 'POST' && path == '/api/items') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final item = {...body, 'id': '${++_seq}'};
          items.add(item);
          return _json(item, 201);
        }
        final consume = RegExp(r'^/api/items/(\w+)/consume$').firstMatch(path);
        if (req.method == 'POST' && consume != null) {
          final item = items.firstWhere((i) => i['id'] == consume.group(1));
          final amount = (jsonDecode(req.body)['amount'] as num).toDouble();
          item['quantity'] = (item['quantity'] as num) - amount;
          if ((item['quantity'] as num) <= 0) {
            items.remove(item);
            return http.Response('', 204);
          }
          return _json(item);
        }
        return http.Response('not found', 404);
      });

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

  void seed(String name, {String location = 'fridge', num quantity = 1}) => items.add({
        'id': '${++_seq}',
        'name': name,
        'category': 'other',
        'quantity': quantity,
        'unit': '個',
        'location': location,
        'expiry_date': null,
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
  await tester.pumpWidget(FridgeStockApp(session: session, inventory: inventory));
  await tester.pumpAndSettle();
  return (backend, storage);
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

    await tester.tap(find.byTooltip('使った'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1個'), findsWidgets);

    await tester.tap(find.byTooltip('使った'));
    await tester.pumpAndSettle();
    expect(find.text('「卵」を使い切りました'), findsOneWidget);
    expect(find.textContaining('まだ食材がありません'), findsOneWidget);
  });
}
