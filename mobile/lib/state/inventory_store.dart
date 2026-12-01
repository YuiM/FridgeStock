import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/item.dart';

/// 在庫一覧の状態。画面はこれを ListenableBuilder で購読する。
class InventoryStore extends ChangeNotifier {
  InventoryStore(this.api, {this.onUnauthorized});

  final ApiClient api;

  /// 家族への参加が取り消されていた（401）ときに呼ばれる
  final VoidCallback? onUnauthorized;

  List<Item> items = const [];
  InventorySummary? summary;
  bool loading = false;
  String? error;

  /// null = すべて
  StorageLocation? locationFilter;
  String query = '';

  int _requestId = 0;

  Future<void> refresh() async {
    final requestId = ++_requestId;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        api.fetchItems(location: locationFilter, query: query),
        api.fetchSummary(),
      ]);
      // 古いリクエストの結果で上書きしない
      if (requestId != _requestId) return;
      items = results[0] as List<Item>;
      summary = results[1] as InventorySummary;
    } on ApiException catch (e) {
      if (requestId != _requestId) return;
      if (e.isUnauthorized) onUnauthorized?.call();
      error = e.message;
    } finally {
      if (requestId == _requestId) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// 家族を切り替えたときなどに表示中のデータを捨てる
  void reset() {
    _requestId++;
    items = const [];
    summary = null;
    error = null;
    loading = false;
    locationFilter = null;
    query = '';
  }

  Future<void> setLocationFilter(StorageLocation? location) {
    locationFilter = location;
    return refresh();
  }

  Future<void> setQuery(String q) {
    query = q;
    return refresh();
  }

  Future<Item> add(ItemInput input) async {
    final item = await api.createItem(input);
    await refresh();
    return item;
  }

  Future<Item> update(String id, ItemInput input) async {
    final item = await api.updateItem(id, input);
    await refresh();
    return item;
  }

  Future<void> remove(String id) async {
    await api.deleteItem(id);
    await refresh();
  }

  /// 使った分を減らす。使い切ったら null。
  Future<Item?> consume(Item item, double amount) async {
    final result = await api.consumeItem(item.id, amount);
    await refresh();
    return result;
  }
}
