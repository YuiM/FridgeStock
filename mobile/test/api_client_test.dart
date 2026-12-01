import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/api/api_client.dart';
import 'package:fridgestock/models/item.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> itemJson({String id = '1', String name = '卵', num quantity = 3}) => {
      'id': id,
      'name': name,
      'category': 'egg',
      'quantity': quantity,
      'unit': '個',
      'location': 'fridge',
      'expiry_date': null,
      'note': null,
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    };

http.Response jsonResponse(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  test('一覧取得で場所と検索語をクエリに付ける', () async {
    late Uri requested;
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        requested = req.url;
        return jsonResponse([itemJson()]);
      }),
    );
    final items = await api.fetchItems(location: StorageLocation.fridge, query: ' 卵 ');
    expect(requested.path, '/api/items');
    expect(requested.queryParameters, {'location': 'fridge', 'q': '卵'});
    expect(items.single.name, '卵');
  });

  test('consume で使い切ったら null を返す', () async {
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        expect(jsonDecode(req.body), {'amount': 1.0});
        return http.Response('', 204);
      }),
    );
    expect(await api.consumeItem('1', 1), isNull);
  });

  test('エラー応答の error メッセージを ApiException にする', () async {
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => jsonResponse({'error': '名前を入力してください'}, 400)),
    );
    await expectLater(
      api.createItem(const ItemInput(
        name: '',
        category: 'other',
        quantity: 1,
        unit: '個',
        location: StorageLocation.fridge,
      )),
      throwsA(isA<ApiException>()
          .having((e) => e.message, 'message', '名前を入力してください')
          .having((e) => e.statusCode, 'statusCode', 400)),
    );
  });

  test('接続できないときは分かりやすいメッセージ', () async {
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );
    await expectLater(
      api.fetchSummary(),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('接続できません'))),
    );
  });
}
