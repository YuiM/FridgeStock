import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/activity.dart';
import '../models/household.dart';
import '../models/item.dart';

/// API のベース URL。`--dart-define=API_BASE_URL=http://192.168.x.x:8080` で上書きできる。
String defaultBaseUrl() {
  const fromEnv = String.fromEnvironment('API_BASE_URL');
  if (fromEnv.isNotEmpty) return fromEnv;
  // Android エミュレータからホスト PC の localhost は 10.0.2.2
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8080';
  }
  return 'http://localhost:8080';
}

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  /// 返事が届かなかった（時間切れ・途中で切れた）。変更はサーバーに届いているかもしれない（F-050）
  bool get noReply => statusCode == null || statusCode == 502 || statusCode == 504;

  /// 家族に参加していない／参加が取り消された
  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? defaultBaseUrl();

  final http.Client _client;
  final String baseUrl;

  /// この端末の家族トークン。null なら未参加。
  String? token;

  static const _timeout = Duration(seconds: 10);

  Map<String, String> _headers({bool json = false}) => {
        if (json) 'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  // ---------- 家族 ----------

  Future<HouseholdSession> createHousehold(String name) async {
    final body = await _send(() => _client.post(_uri('/api/households'),
        headers: _headers(json: true), body: jsonEncode({'name': name})));
    return HouseholdSession.fromJson(body as Map<String, dynamic>);
  }

  Future<HouseholdSession> joinHousehold(String inviteCode) async {
    final body = await _send(() => _client.post(_uri('/api/households/join'),
        headers: _headers(json: true), body: jsonEncode({'invite_code': inviteCode})));
    return HouseholdSession.fromJson(body as Map<String, dynamic>);
  }

  Future<Household> fetchHousehold() async {
    final body = await _send(() => _client.get(_uri('/api/household'), headers: _headers()));
    return Household.fromJson(body as Map<String, dynamic>);
  }

  Future<Household> regenerateInviteCode() async {
    final body = await _send(
        () => _client.post(_uri('/api/household/invite-code'), headers: _headers()));
    return Household.fromJson(body as Map<String, dynamic>);
  }

  /// この端末だけ家族から抜ける
  Future<void> leaveHousehold() async {
    await _send(() => _client.delete(_uri('/api/session'), headers: _headers()));
  }

  // ---------- 在庫 ----------

  Future<List<Item>> fetchItems({StorageLocation? location, String? query}) async {
    final params = <String, String>{
      if (location != null) 'location': location.name,
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    };
    final body = await _send(() => _client.get(
        _uri('/api/items', params.isEmpty ? null : params),
        headers: _headers()));
    return (body as List).map((e) => Item.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<InventorySummary> fetchSummary({int soonDays = 3}) async {
    final body = await _send(() => _client.get(
        _uri('/api/summary', {'soon_days': '$soonDays'}),
        headers: _headers()));
    return InventorySummary.fromJson(body as Map<String, dynamic>);
  }

  Future<Item> createItem(ItemInput input) async {
    final body = await _send(() => _client.post(_uri('/api/items'),
        headers: _headers(json: true), body: jsonEncode(input.toJson())));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  Future<Item> updateItem(String id, ItemInput input) async {
    final body = await _send(() => _client.patch(_uri('/api/items/$id'),
        headers: _headers(json: true), body: jsonEncode(input.toJson())));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  /// 数量だけを変える（よく買う物を同じ在庫に足す・その取り消し）
  Future<Item> setQuantity(String id, double quantity) async {
    final body = await _send(() => _client.patch(_uri('/api/items/$id'),
        headers: _headers(json: true), body: jsonEncode({'quantity': quantity})));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  /// 期限だけを変える（「開けた」とその取り消し）。null なら期限なし
  Future<Item> setExpiry(String id, DateTime? expiry) async {
    final body = await _send(() => _client.patch(_uri('/api/items/$id'),
        headers: _headers(json: true),
        body: jsonEncode({'expiry_date': expiry == null ? null : formatDate(expiry)})));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  Future<void> deleteItem(String id) async {
    await _send(() => _client.delete(_uri('/api/items/$id'), headers: _headers()));
  }

  /// 使った分だけ減らす。使い切って削除された場合は null。
  Future<Item?> consumeItem(String id, double amount) async {
    final body = await _send(() => _client.post(_uri('/api/items/$id/consume'),
        headers: _headers(json: true), body: jsonEncode({'amount': amount})));
    return body == null ? null : Item.fromJson(body as Map<String, dynamic>);
  }

  // ---------- 捨てた物（F-004） ----------

  /// 捨てる（[amount] を省略すると残り全部）。在庫が残れば `item`、捨てた記録の id を `discardId` に
  Future<({Item? item, String discardId})> discardItem(String id, {double? amount}) async {
    final body = await _send(() => _client.post(_uri('/api/items/$id/discard'),
        headers: _headers(json: true), body: jsonEncode({'amount': ?amount}))) as Map<String, dynamic>;
    final item = body['item'];
    return (
      item: item == null ? null : Item.fromJson(item as Map<String, dynamic>),
      discardId: (body['discard'] as Map<String, dynamic>)['id'] as String,
    );
  }

  /// 捨てた記録を消す（取り消し用）
  Future<void> deleteDiscard(String discardId) async {
    await _send(() => _client.delete(_uri('/api/discards/$discardId'), headers: _headers()));
  }

  /// この [days] 日で捨てた物。[limit] は名前ごとの件数（サーバーの既定は5、上限100）
  Future<DiscardSummary> fetchDiscardSummary({int days = 30, int? limit}) async {
    final body = await _send(() => _client.get(
        _uri('/api/discards/summary', {'days': '$days', if (limit != null) 'limit': '$limit'}),
        headers: _headers()));
    return DiscardSummary.fromJson(body as Map<String, dynamic>);
  }

  /// この [days] 日の記録（F-024）
  Future<Activity> fetchActivity({int days = 7}) async {
    final body = await _send(() => _client.get(_uri('/api/activity', {'days': '$days'}), headers: _headers()));
    return Activity.fromJson(body as Map<String, dynamic>);
  }

  // ---------- よく買う物（家族で共有） ----------

  Future<List<dynamic>> fetchQuickAdds() async =>
      await _send(() => _client.get(_uri('/api/quick-adds'), headers: _headers())) as List<dynamic>;

  Future<Map<String, dynamic>> recordQuickAdd(Map<String, dynamic> template) async =>
      await _send(() => _client.post(_uri('/api/quick-adds'),
          headers: _headers(json: true), body: jsonEncode(template))) as Map<String, dynamic>;

  Future<Map<String, dynamic>> restoreQuickAdd(Map<String, dynamic> template) async =>
      await _send(() => _client.post(_uri('/api/quick-adds/restore'),
          headers: _headers(json: true), body: jsonEncode(template))) as Map<String, dynamic>;

  Future<void> forgetQuickAdd(String name) async {
    await _send(() => _client.delete(_uri('/api/quick-adds', {'name': name}), headers: _headers()));
  }

  Future<List<dynamic>> importQuickAdds(List<Map<String, dynamic>> templates) async =>
      await _send(() => _client.post(_uri('/api/quick-adds/import'),
          headers: _headers(json: true), body: jsonEncode({'items': templates}))) as List<dynamic>;

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    final http.Response res;
    try {
      res = await request().timeout(_timeout);
    } catch (e) {
      throw ApiException('サーバーに接続できません（$baseUrl）');
    }
    final text = utf8.decode(res.bodyBytes);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return text.isEmpty ? null : jsonDecode(text);
    }
    String message = 'エラーが発生しました（${res.statusCode}）';
    try {
      final err = jsonDecode(text);
      if (err is Map && err['error'] is String) message = err['error'] as String;
    } catch (_) {}
    throw ApiException(message, statusCode: res.statusCode);
  }

  void close() => _client.close();
}
