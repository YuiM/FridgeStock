import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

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

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? defaultBaseUrl();

  final http.Client _client;
  final String baseUrl;

  static const _jsonHeaders = {'content-type': 'application/json'};
  static const _timeout = Duration(seconds: 10);

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  Future<List<Item>> fetchItems({StorageLocation? location, String? query}) async {
    final params = <String, String>{
      if (location != null) 'location': location.name,
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
    };
    final body = await _send(() => _client.get(_uri('/api/items', params.isEmpty ? null : params)));
    return (body as List).map((e) => Item.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<InventorySummary> fetchSummary({int soonDays = 3}) async {
    final body = await _send(
        () => _client.get(_uri('/api/summary', {'soon_days': '$soonDays'})));
    return InventorySummary.fromJson(body as Map<String, dynamic>);
  }

  Future<Item> createItem(ItemInput input) async {
    final body = await _send(() => _client.post(_uri('/api/items'),
        headers: _jsonHeaders, body: jsonEncode(input.toJson())));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  Future<Item> updateItem(String id, ItemInput input) async {
    final body = await _send(() => _client.patch(_uri('/api/items/$id'),
        headers: _jsonHeaders, body: jsonEncode(input.toJson())));
    return Item.fromJson(body as Map<String, dynamic>);
  }

  Future<void> deleteItem(String id) async {
    await _send(() => _client.delete(_uri('/api/items/$id')));
  }

  /// 使った分だけ減らす。使い切って削除された場合は null。
  Future<Item?> consumeItem(String id, double amount) async {
    final body = await _send(() => _client.post(_uri('/api/items/$id/consume'),
        headers: _jsonHeaders, body: jsonEncode({'amount': amount})));
    return body == null ? null : Item.fromJson(body as Map<String, dynamic>);
  }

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
