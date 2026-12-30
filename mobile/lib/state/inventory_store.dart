import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/food_guide.dart';
import '../models/item.dart';
import '../models/opened_guide.dart';
import 'stock_check.dart';

/// 最後に読めてからこの時間がたったら、読み直すまで「最新ではないかもしれない」と知らせる（ふだんは30秒ごとに読んでいる）
const staleAfter = Duration(minutes: 1);

/// 在庫一覧の状態。画面はこれを ListenableBuilder で購読する。
class InventoryStore extends ChangeNotifier {
  InventoryStore(this.api, {this.onUnauthorized});

  final ApiClient api;

  /// 家族への参加が取り消されていた（401）ときに呼ばれる
  final VoidCallback? onUnauthorized;

  /// 画面に出す在庫（場所の絞り込み・検索のあと）
  List<Item> items = const [];

  /// 家族の在庫すべて（絞り込み前）
  List<Item> all = const [];
  InventorySummary? summary;

  /// この30日で捨てた物（F-004）。古いサーバー（API がない）や読めなかったときは null
  DiscardSummary? discards;
  bool loading = false;
  String? error;

  /// null = すべて
  StorageLocation? locationFilter;
  String query = '';

  /// 検索中の「家にある？」の答え（F-030②）。場所の絞り込みに関係なく家族の在庫すべてから。検索していなければ null
  StockCheck? stockCheck;

  /// 最後に在庫を読めた時刻
  DateTime? loadedAt;

  /// 出している一覧・答えが、最新ではないかもしれない（検索・絞り込みのあとの読み直しに失敗した）。
  /// 圏外の店でも「家にある？」に答えられるように一覧は残し、画面で [loadedAt] の時点の内容だと知らせる
  bool stale = false;

  /// 手元の一覧が、在庫を変える前のものかもしれない。変えたあとの読み直し（[refresh]）を始めてから、読めるまで
  bool _outdated = false;

  /// [_outdated] の一覧・答えを画面に出さない（数量が古く、「使った」を二重に押せてしまうため）。
  /// 読めなかったとき・読み直しの途中に検索や絞り込みをしたときに立てる。
  /// ふつうの読み直しでは立てず、一覧を出したままにする（押すたびに画面がちらつかないように）
  bool hideList = false;

  /// 在庫を変える操作の返事が届かず、読み直しもまだできていない（F-050）。
  /// 圏外の店でも「家にある？」に答えられるように一覧は残すが、数量が古いかもしれないので「使った」などは押せなくする
  bool unsure = false;

  int _requestId = 0;

  /// 家族のほかの端末の変更を取りに行く読み直し（F-033）が走っているか
  bool _quietRunning = false;

  /// 家族の変更を読み直す（F-033：アプリに戻ったとき・ほかの画面から戻ったとき・一定時間ごと）。
  /// [refresh] と違い、読み込み中の表示を出さず、電波が悪くて読めなくてもエラーにしない
  /// （出ている一覧をそのまま残す）。中身が変わったときだけ画面を描き直す（行が勝手に動かない）。
  /// ほかの読み込みの最中なら何もしない。
  Future<void> refreshQuietly() async {
    if (loading || _quietRunning) return;
    _quietRunning = true;
    final requestId = ++_requestId;
    try {
      final discardsFuture = api.fetchDiscardSummary().then<DiscardSummary?>((d) => d, onError: (_) => null);
      final results = await Future.wait([api.fetchItems(), api.fetchSummary()]);
      final d = await discardsFuture;
      // その間に自分の操作で読み直した結果を、古い結果で上書きしない
      if (requestId != _requestId) return;
      var changed = _apply(results[0] as List<Item>, results[1] as InventorySummary);
      if (d != null && d.signature != discards?.signature) {
        discards = d;
        changed = true;
      }
      if (changed) notifyListeners();
    } on ApiException catch (e) {
      if (requestId != _requestId) return;
      if (e.isUnauthorized) {
        onUnauthorized?.call();
        error = e.message;
        notifyListeners();
      }
      // それ以外（電波・サーバーの一時的な失敗）は黙って次の機会を待つ
    } catch (_) {
      // 通信の失敗は黙って次の機会を待つ
    } finally {
      _quietRunning = false;
    }
  }

  /// 前に読み込んだ家族の在庫すべて（絞り込み前）と集計の中身。変わったかを比べる（F-033）
  String? _loadedSignature;

  /// 読み込んだ在庫を、いまの絞り込み・検索で当てはめる。前に読んだ中身から変わっていれば true
  bool _apply(List<Item> all, InventorySummary s) {
    final signature = [
      for (final i in all) i.signature,
      '${s.total}/${s.expired}/${s.expiringSoon}',
    ].join('\n');
    final changed = signature != _loadedSignature || error != null || stale || hideList || unsure;
    _loadedSignature = signature;
    loadedAt = DateTime.now();
    stale = false;
    unsure = false;
    _outdated = false;
    hideList = false;
    this.all = all;
    _filter();
    summary = s;
    error = null;
    return changed;
  }

  /// 読み込んである在庫を、いまの絞り込み・検索で絞り、「家にある？」の答えを出す
  void _filter() {
    final q = query;
    final loc = locationFilter;
    items = all
        .where((i) => loc == null || i.location == loc)
        .where((i) => FoodGuide.matchesQuery(i.name, q))
        .toList();
    stockCheck = q.trim().isEmpty ? null : checkStock(q, all);
  }

  /// 在庫を読み直す。[keepOnFailure] なら、読めなくても前に読んだ一覧を [stale] にして残す
  /// （在庫を変えたあとの読み直しでは使わない。変える前の数量のまま出て、二重に押されるため）
  Future<void> refresh({bool keepOnFailure = false}) async {
    final requestId = ++_requestId;
    if (!keepOnFailure) _outdated = true;
    final keep = keepOnFailure && _canKeep;
    // しばらく読めていないなら、返事を待つあいだも最新のように見せない
    if (keep && DateTime.now().difference(loadedAt!) > staleAfter) stale = true;
    loading = true;
    error = null;
    notifyListeners();
    try {
      // 捨てた物の集計は、読めなくても一覧は出す（古いサーバーには API がない）
      final discardsFuture = api.fetchDiscardSummary().then<DiscardSummary?>((d) => d, onError: (_) => null);
      final results = await Future.wait([
        // 検索は端末で絞る（F-021）：サーバーの検索は文字の部分一致だけで、
        // 「たまご」で「卵」・「ぎゅうにゅう」で「牛乳」が出ないため。家族の在庫は多くても数百件
        // 場所も端末で絞る（F-030②：検索では、絞り込んだ場所以外にあるかも知らせるため）
        api.fetchItems(),
        api.fetchSummary(),
      ]);
      // 古いリクエストの結果で上書きしない
      if (requestId != _requestId) return;
      _apply(results[0] as List<Item>, results[1] as InventorySummary);
      final d = await discardsFuture;
      if (requestId != _requestId) return;
      discards = d;
    } on ApiException catch (e) {
      if (requestId != _requestId) return;
      if (e.isUnauthorized) onUnauthorized?.call();
      if (keep && !e.isUnauthorized) {
        stale = true;
      } else {
        error = e.message;
        // このあとの再読み込み・検索の途中に、古い一覧を出さない
        if (_outdated) _hideList();
      }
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
    all = const [];
    summary = null;
    discards = null;
    stockCheck = null;
    error = null;
    loading = false;
    _loadedSignature = null;
    loadedAt = null;
    stale = false;
    unsure = false;
    _outdated = false;
    hideList = false;
    locationFilter = null;
    query = '';
  }

  Future<void> setLocationFilter(StorageLocation? location) {
    locationFilter = location;
    _filterLoaded();
    return refresh(keepOnFailure: true);
  }

  Future<void> setQuery(String q) {
    query = q;
    // 店内の弱い電波でも待たせないように、読み込んである在庫で先に答え、そのあと読み直す（F-045）
    _filterLoaded();
    return refresh(keepOnFailure: true);
  }

  /// 前に読んだ一覧を、そのまま出してよいか
  bool get _canKeep => loadedAt != null && error == null && !_outdated;

  /// 読み込んである在庫で先に答える。出してよい一覧でなければ、読めるまで隠す
  void _filterLoaded() {
    if (_canKeep) {
      _filter();
    } else {
      _hideList();
    }
  }

  void _hideList() {
    hideList = true;
    stockCheck = null;
  }

  /// 在庫を変える操作を送る。返事が届かなかったときは、サーバーには届いているかもしれないので、
  /// 読み直して、いまの数量を出す（もう一度押して二重に減らさないように。F-050）。
  /// [unsureMessage] は、もう一度押すと数がずれる操作のときの案内
  Future<T> _change<T>(Future<T> Function() send, {String? unsureMessage}) async {
    try {
      return await send();
    } on ApiException catch (e) {
      if (!e.noReply) rethrow;
      unsure = true;
      await refresh(keepOnFailure: true);
      if (unsureMessage != null) throw ApiException(unsureMessage);
      if (unsure || error != null) rethrow; // 読み直しもできない。画面に「再読み込み」が出ている
      throw ApiException('返事がなく、記録できたか分かりません。一覧で確かめてから、もう一度押してください');
    }
  }

  Future<Item> add(ItemInput input) async {
    final item = await _change(() => api.createItem(input));
    await refresh();
    return item;
  }

  /// よく買う物のワンタップ追加。同じ名前・単位・場所・期限の在庫があれば、
  /// 行を増やさずその数量に足す（期限が違う物は家族が分けて管理したいので別の行にする）。
  Future<QuickAddOutcome> addOrMerge(ItemInput input) async {
    // 家族の在庫すべてを読む：表記ゆれ・読みが違う前の分（F-030①）も知らせるため
    final candidates = await api.fetchItems();
    Item? same;
    for (final i in candidates) {
      if (isSameStock(i, input)) {
        same = i;
        break;
      }
    }
    final before = same;
    final item = await _change(() => before == null
        ? api.createItem(input)
        : api.setQuantity(before.id, before.quantity + input.quantity));
    final others = sameFoodInStock(input.name, candidates).where((i) => i.id != same?.id).toList();
    await refresh();
    return QuickAddOutcome(
      item: item,
      added: input.quantity,
      previousQuantity: same?.quantity,
      others: others,
    );
  }

  /// まとめて追加（F-034）。家族の在庫は最初に1回だけ読み、1品ずつ [addOrMerge] と同じく
  /// 同じ在庫があれば数量を足す。読み直しは最後に1回。途中で失敗したら、そこまでに入った分を
  /// [BulkAddFailure] に入れて投げる（取り消せるように）。
  Future<List<QuickAddOutcome>> addAllOrMerge(List<ItemInput> inputs) async {
    final candidates = await api.fetchItems();
    final outcomes = <QuickAddOutcome>[];
    try {
      for (final input in inputs) {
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
        outcomes.add(QuickAddOutcome(item: item, added: input.quantity, previousQuantity: same?.quantity));
      }
    } on ApiException catch (e) {
      await refresh();
      throw BulkAddFailure(e.message, outcomes);
    }
    await refresh();
    return outcomes;
  }

  /// [addAllOrMerge] を取り消す（後ろから順に）
  Future<void> undoAll(List<QuickAddOutcome> outcomes) async {
    try {
      for (final o in outcomes.reversed) {
        if (o.previousQuantity == null) {
          await api.deleteItem(o.item.id);
        } else {
          await api.setQuantity(o.item.id, o.previousQuantity!);
        }
      }
    } finally {
      await refresh();
    }
  }

  /// [addOrMerge] を取り消す（新しい行なら消し、足した分なら元の数量に戻す）
  Future<void> undoQuickAdd(QuickAddOutcome outcome) async {
    final previous = outcome.previousQuantity;
    await _change<void>(() => previous == null
        ? api.deleteItem(outcome.item.id)
        : api.setQuantity(outcome.item.id, previous));
    await refresh();
  }

  Future<Item> update(String id, ItemInput input) async {
    final item = await _change(() => api.updateItem(id, input));
    await refresh();
    return item;
  }

  Future<void> remove(String id) async {
    await _change(() => api.deleteItem(id));
    await refresh();
  }

  /// 使った分を減らす。使い切ったら null。
  Future<Item?> consume(Item item, double amount) async {
    final result = await _change(() => api.consumeItem(item.id, amount));
    await refresh();
    return result;
  }

  /// 献立に使った物をまとめて減らす（F-006 段階2）。量を選んでいるあいだに家族が使った分をもう一度減らさないように、
  /// いまの在庫を読んでから、残っている分だけを減らす。途中で失敗したら、そこまでに減らした分を
  /// [CookFailure] に入れて投げる（取り消せるように）
  Future<CookOutcome> cook(List<({Item item, double amount})> uses) async {
    final stock = await api.fetchItems();
    final used = <UsedStock>[];
    final missing = <String>[];
    for (final (i, u) in uses.indexed) {
      final before = stock.where((s) => s.id == u.item.id && s.quantity > 0).firstOrNull;
      if (before == null) {
        missing.add(u.item.name);
        continue;
      }
      final amount = u.amount < before.quantity ? u.amount : before.quantity;
      try {
        final after = await api.consumeItem(before.id, amount);
        used.add(UsedStock(before: before, amount: amount, after: after));
      } on ApiException catch (e) {
        if (e.noReply) unsure = true;
        await refresh(keepOnFailure: e.noReply);
        final rest = [for (final r in uses.skip(i + 1)) '「${r.item.name}」'].join();
        throw CookFailure(
          [
            e.noReply
                ? '返事がなく、「${before.name}」を減らせたか分かりません。一覧で確かめてください'
                : '「${before.name}」を減らせませんでした（${e.message}）',
            if (rest.isNotEmpty) '$restはまだ減らしていません',
          ].join('。'),
          used,
          statusCode: e.statusCode,
        );
      }
    }
    await refresh();
    return CookOutcome(used: used, missing: missing);
  }

  /// [cook] を取り消す。その間に家族が使った分を戻さないように、いまの在庫を読み、減らした分だけを足す。
  /// 使い切って消えた物は同じ内容で作り直す
  Future<void> undoCook(List<UsedStock> used) async {
    final stock = await api.fetchItems();
    for (final (i, u) in used.indexed) {
      final now = stock.where((s) => s.id == u.before.id).firstOrNull;
      final rest = [for (final r in used.skip(i + 1)) '「${r.before.name}」'].join();
      final note = rest.isEmpty ? '' : '。$restはまだ戻していません';
      try {
        await _change<void>(
          () => now == null
              ? api.createItem(_copyOf(u.before, quantity: u.amount))
              : api.setQuantity(now.id, now.quantity + u.amount),
          unsureMessage: '返事がなく、「${u.before.name}」を戻せたか分かりません。一覧で確かめてください$note',
        );
      } on ApiException catch (e) {
        if (e.statusCode == null) rethrow; // 届いたか分からないときの案内は、もう付いている
        await refresh();
        throw ApiException('「${u.before.name}」を戻せませんでした（${e.message}）$note', statusCode: e.statusCode);
      }
    }
    await refresh();
  }

  /// 捨てる（F-004）。「使った」とは別に数える。[amount] を省略すると残り全部（④ 一部だけ捨てる）
  Future<DiscardOutcome> discard(Item item, {double? amount}) async {
    final r = await _change(() => api.discardItem(item.id, amount: amount));
    await refresh();
    return DiscardOutcome(after: r.item, discardId: r.discardId);
  }

  /// [discard] を取り消す。捨てた記録を消し、在庫を元に戻す
  Future<void> undoDiscard(Item before, DiscardOutcome outcome) async {
    await _change(() => api.deleteDiscard(outcome.discardId));
    await undoConsume(before, outcome.after);
  }

  /// 古い在庫を片付ける（F-029：新しく買った物を登録するときに、前の分を「使い切った」）。
  /// 数量 0 の在庫は「使った」が送れないので消す。取り消しは [undoConsume]（after は null）
  Future<void> finish(Item item) async {
    await _change<void>(() =>
        item.quantity > 0 ? api.consumeItem(item.id, item.quantity) : api.deleteItem(item.id));
    await refresh();
  }

  /// [consume] を取り消す。[before] は使う前の在庫、[after] は consume の戻り値。
  /// 使い切って消えた物は同じ内容で作り直す（id は新しくなる）。
  Future<void> undoConsume(Item before, Item? after) async {
    await _change<void>(() => after != null
        ? api.setQuantity(before.id, before.quantity)
        : api.createItem(_copyOf(before)));
    await refresh();
  }

  static ItemInput _copyOf(Item i, {double? quantity, DateTime? expiryDate}) => ItemInput(
        name: i.name,
        category: i.category,
        quantity: quantity ?? i.quantity,
        unit: i.unit,
        location: i.location,
        expiryDate: expiryDate ?? i.expiryDate,
        note: i.note,
      );

  /// 「開けた」（F-043）：期限を、開けてからの目安まで縮める。
  /// [onlyOne] なら1つだけを別の行に分けて縮め、まだ開けていない残りの期限は変えない。
  /// 画面を開いているあいだに家族が使った分を戻さないように、いまの在庫を読んでから変える
  Future<OpenOutcome> open(Item item, {required bool onlyOne}) async {
    final stock = await api.fetchItems();
    final before = stock.where((i) => i.id == item.id).firstOrNull;
    final expiry = before == null ? null : openedExpiry(before, DateTime.now());
    if (before == null || expiry == null) {
      await refresh();
      throw ApiException(
        before == null
            ? '「${item.name}」はもう在庫にありません。家族が使い切ったかもしれません'
            : '「${before.name}」の期限は、もう短くなっています',
        statusCode: 409,
      );
    }
    final OpenOutcome outcome;
    if (onlyOne && before.quantity > 1) {
      // 先に分けた行を作る（途中で切れても、家にある物が一覧から消えないように）
      final message = _splitUnsure(before, stock);
      final opened = await _change(
        () => api.createItem(_copyOf(before, quantity: 1, expiryDate: expiry)),
        unsureMessage: message,
      );
      try {
        await _change(() => api.consumeItem(before.id, 1), unsureMessage: message);
      } on ApiException catch (e) {
        // はっきり断られたときだけ、作った行を片付ける。届いたか分からないときは残し、一覧で確かめてもらう
        if (!e.noReply) {
          try {
            await api.deleteItem(opened.id);
          } on ApiException {
            // 片付けられなくても、もとの失敗を知らせる
          }
          await refresh();
        }
        rethrow;
      }
      outcome = OpenOutcome(before: before, expiry: expiry, splitId: opened.id);
    } else {
      await _change(() => api.setExpiry(before.id, expiry));
      outcome = OpenOutcome(before: before, expiry: expiry);
    }
    await refresh();
    return outcome;
  }

  /// 2回に分けて送る途中で返事が切れたときの案内。もう一度押すと数がずれるので、合計を見て直してもらう。
  /// 合計は、変える直前の在庫 [stock] にある同じ名前・単位の行を全部足す（前に開けた1本の行などもあるため）
  static String _splitUnsure(Item item, List<Item> stock) {
    final name = normalizeFoodName(item.name);
    final total = stock
        .where((i) => normalizeFoodName(i.name) == name && i.unit.trim() == item.unit.trim())
        .fold<double>(0, (sum, i) => sum + i.quantity);
    return '返事が途中で切れました。一覧の「${item.name}」は全部で${formatQuantity(total)}${item.unit}のはずです。'
        'ちがうときは、行を押して数量を直してください';
  }

  /// [open] を取り消す。1つだけ分けたときは、いまの在庫を読んでから戻す
  /// （その間に家族が使った分を戻さないように）
  Future<void> undoOpen(OpenOutcome o) async {
    final splitId = o.splitId;
    if (splitId == null) {
      await _change(() => api.setExpiry(o.before.id, o.before.expiryDate));
    } else {
      final now = await api.fetchItems();
      final opened = now.where((i) => i.id == splitId).firstOrNull;
      final rest = now.where((i) => i.id == o.before.id).firstOrNull;
      if (opened == null) {
        await refresh();
        throw ApiException('開けた「${o.before.name}」はもう在庫にないので、取り消しませんでした', statusCode: 409);
      }
      if (rest == null) {
        // 残りは家族が使い切った。開けた行の期限だけを戻す
        await _change(() => api.setExpiry(splitId, o.before.expiryDate));
      } else {
        // 先に数を戻す（途中で切れても、家にある物が一覧から消えないように）
        final total = rest.quantity + opened.quantity;
        final message = _splitUnsure(o.before, now);
        await _change(() => api.setQuantity(rest.id, total), unsureMessage: message);
        await _change(() => api.deleteItem(splitId), unsureMessage: message);
      }
    }
    await refresh();
  }
}

/// 献立に使って減らした在庫1つ
class UsedStock {
  const UsedStock({required this.before, required this.amount, required this.after});

  /// 減らす直前の在庫
  final Item before;

  /// 実際に減らした量
  final double amount;

  /// 減らしたあとの在庫。使い切って消えたら null
  final Item? after;

  /// お知らせに出す言い方（「卵」残り 8個）
  String get label => after == null ? '「${before.name}」使い切り' : '「${before.name}」残り ${after!.quantityLabel}';
}

/// [InventoryStore.cook] の結果
class CookOutcome {
  const CookOutcome({required this.used, required this.missing});

  final List<UsedStock> used;

  /// 量を選んでいるあいだに家族が使い切っていて、減らさなかった物の名前
  final List<String> missing;
}

/// [InventoryStore.cook] の途中で失敗した（[used] はそれまでに減らした分）
class CookFailure extends ApiException {
  CookFailure(super.message, this.used, {super.statusCode});
  final List<UsedStock> used;
}

/// [InventoryStore.discard] の結果
class DiscardOutcome {
  const DiscardOutcome({required this.after, required this.discardId});

  /// 捨てたあとの在庫。全部捨てて消えたら null
  final Item? after;

  /// 捨てた記録の id（取り消しに使う）
  final String discardId;
}

/// [InventoryStore.open] の結果
class OpenOutcome {
  const OpenOutcome({required this.before, required this.expiry, this.splitId});

  /// 開ける前の在庫
  final Item before;

  /// 縮めた期限
  final DateTime expiry;

  /// 1つだけ分けたときの、開けた物の行の id
  final String? splitId;
}

/// まとめて追加の途中で失敗した（[added] はそれまでに入った分）
class BulkAddFailure extends ApiException {
  BulkAddFailure(super.message, this.added);
  final List<QuickAddOutcome> added;
}

/// [InventoryStore.addOrMerge] の結果
class QuickAddOutcome {
  const QuickAddOutcome({
    required this.item,
    required this.added,
    this.previousQuantity,
    this.others = const [],
  });

  /// 家にある前の分（同じ物で期限や場所が違う在庫。F-030①）。期限の近い順
  final List<Item> others;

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

/// 追加しようとしている名前と同じ物の在庫（F-029：重複購入と古い物の置き忘れを防ぐ）。
/// 表記ゆれ（ひらがな・カタカナ・全角英数字・大文字小文字・空白）をそろえて同じ名前か、
/// 目安の辞書で同じ食材（「たまご」と「卵」）なら同じ物とみなす。期限の近い順（期限なしは後ろ）。
List<Item> sameFoodInStock(String name, Iterable<Item> stock) {
  final key = normalizeFoodName(name);
  if (key.isEmpty) return const [];
  final guide = FoodGuide.lookup(name);
  bool same(Item i) {
    final k = normalizeFoodName(i.name);
    if (k == key) return true;
    if (guide == null) return false;
    // 辞書で同じ食材：両方の名前が辞書の名前・読みそのもの（「低脂肪牛乳」と「牛乳」は別の物として扱う）
    final names = guide.names.map(normalizeFoodName).toSet();
    return names.contains(key) && names.contains(k);
  }

  return stock.where(same).toList()..sort(compareByExpiry);
}
