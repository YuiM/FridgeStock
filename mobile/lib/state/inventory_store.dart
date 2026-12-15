import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/food_guide.dart';
import '../models/item.dart';

/// 在庫一覧の状態。画面はこれを ListenableBuilder で購読する。
class InventoryStore extends ChangeNotifier {
  InventoryStore(this.api, {this.onUnauthorized});

  final ApiClient api;

  /// 家族への参加が取り消されていた（401）ときに呼ばれる
  final VoidCallback? onUnauthorized;

  List<Item> items = const [];
  InventorySummary? summary;

  /// この30日で捨てた物（F-004）。古いサーバー（API がない）や読めなかったときは null
  DiscardSummary? discards;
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
      // 捨てた物の集計は、読めなくても一覧は出す（古いサーバーには API がない）
      final discardsFuture = api.fetchDiscardSummary().then<DiscardSummary?>((d) => d, onError: (_) => null);
      final results = await Future.wait([
        // 検索は端末で絞る（F-021）：サーバーの検索は文字の部分一致だけで、
        // 「たまご」で「卵」・「ぎゅうにゅう」で「牛乳」が出ないため。家族の在庫は多くても数百件
        api.fetchItems(location: locationFilter),
        api.fetchSummary(),
      ]);
      // 古いリクエストの結果で上書きしない
      if (requestId != _requestId) return;
      final q = query;
      items = (results[0] as List<Item>)
          .where((i) => FoodGuide.matchesQuery(i.name, q))
          .toList();
      summary = results[1] as InventorySummary;
      final d = await discardsFuture;
      if (requestId != _requestId) return;
      discards = d;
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
    discards = null;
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

  /// よく買う物のワンタップ追加。同じ名前・単位・場所・期限の在庫があれば、
  /// 行を増やさずその数量に足す（期限が違う物は家族が分けて管理したいので別の行にする）。
  Future<QuickAddOutcome> addOrMerge(ItemInput input) async {
    final candidates = await api.fetchItems(query: input.name);
    Item? same;
    for (final i in candidates) {
      if (isSameStock(i, input)) {
        same = i;
        break;
      }
    }
    final item = same == null
        ? await api.createItem(input)
        : await api.setQuantity(same.id, same.quantity + input.quantity);
    await refresh();
    return QuickAddOutcome(
      item: item,
      added: input.quantity,
      previousQuantity: same?.quantity,
    );
  }

  /// [addOrMerge] を取り消す（新しい行なら消し、足した分なら元の数量に戻す）
  Future<void> undoQuickAdd(QuickAddOutcome outcome) async {
    final previous = outcome.previousQuantity;
    if (previous == null) {
      await api.deleteItem(outcome.item.id);
    } else {
      await api.setQuantity(outcome.item.id, previous);
    }
    await refresh();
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

  /// 捨てる（F-004）。在庫の残り全部を捨てたことにする（「使った」とは別に数える）
  Future<DiscardOutcome> discard(Item item) async {
    final r = await api.discardItem(item.id);
    await refresh();
    return DiscardOutcome(after: r.item, discardId: r.discardId);
  }

  /// [discard] を取り消す。捨てた記録を消し、在庫を元に戻す
  Future<void> undoDiscard(Item before, DiscardOutcome outcome) async {
    await api.deleteDiscard(outcome.discardId);
    await undoConsume(before, outcome.after);
  }

  /// [consume] を取り消す。[before] は使う前の在庫、[after] は consume の戻り値。
  /// 使い切って消えた物は同じ内容で作り直す（id は新しくなる）。
  Future<void> undoConsume(Item before, Item? after) async {
    if (after != null) {
      await api.setQuantity(before.id, before.quantity);
    } else {
      await api.createItem(ItemInput(
        name: before.name,
        category: before.category,
        quantity: before.quantity,
        unit: before.unit,
        location: before.location,
        expiryDate: before.expiryDate,
        note: before.note,
      ));
    }
    await refresh();
  }
}

/// [InventoryStore.discard] の結果
class DiscardOutcome {
  const DiscardOutcome({required this.after, required this.discardId});

  /// 捨てたあとの在庫。全部捨てて消えたら null
  final Item? after;

  /// 捨てた記録の id（取り消しに使う）
  final String discardId;
}

/// [InventoryStore.addOrMerge] の結果
class QuickAddOutcome {
  const QuickAddOutcome({
    required this.item,
    required this.added,
    this.previousQuantity,
  });

  /// 追加した（または数量を足した）在庫
  final Item item;

  /// 足した数量
  final double added;

  /// 既存の在庫に足したときの、足す前の数量。新しい行なら null
  final double? previousQuantity;

  bool get merged => previousQuantity != null;
}

/// 同じ在庫として数量をまとめてよいか（名前は大文字小文字と前後の空白を無視）
bool isSameStock(Item item, ItemInput input) {
  bool sameDate(DateTime? a, DateTime? b) => a == null || b == null
      ? a == b
      : a.year == b.year && a.month == b.month && a.day == b.day;
  return item.name.trim().toLowerCase() == input.name.trim().toLowerCase() &&
      item.unit.trim() == input.unit.trim() &&
      item.location == input.location &&
      sameDate(item.expiryDate, input.expiryDate);
}
