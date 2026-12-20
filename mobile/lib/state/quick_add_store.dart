import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/item.dart';

/// よく買う物の1件。前回追加したときの内容と、追加した回数を覚えておく。
class QuickAddTemplate {
  const QuickAddTemplate({
    required this.name,
    required this.category,
    required this.quantity,
    required this.unit,
    required this.location,
    this.expiryDays,
    required this.count,
    required this.lastUsed,
  });

  final String name;
  final String category;
  final double quantity;
  final String unit;
  final StorageLocation location;

  /// 追加した日から期限までの日数（期限なしは null）。次回は「今日 + この日数」を期限にする
  final int? expiryDays;

  final int count;
  final DateTime lastUsed;

  ItemInput toInput(DateTime today) {
    final t = DateTime(today.year, today.month, today.day);
    return ItemInput(
      name: name,
      category: category,
      quantity: quantity,
      unit: unit,
      location: location,
      expiryDate: expiryDays == null ? null : t.add(Duration(days: expiryDays!)),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'category': category,
        'quantity': quantity,
        'unit': unit,
        'location': location.name,
        'expiry_days': expiryDays,
        'count': count,
        // サーバー（UTC の日時）に送れるよう UTC で持つ
        'last_used': lastUsed.toUtc().toIso8601String(),
      };

  factory QuickAddTemplate.fromJson(Map<String, dynamic> json) => QuickAddTemplate(
        name: json['name'] as String,
        category: json['category'] as String? ?? 'other',
        quantity: (json['quantity'] as num?)?.toDouble() ?? 1,
        unit: json['unit'] as String? ?? '',
        location: StorageLocation.fromJson(json['location'] as String? ?? 'fridge'),
        expiryDays: (json['expiry_days'] as num?)?.toInt(),
        count: (json['count'] as num?)?.toInt() ?? 1,
        lastUsed: DateTime.tryParse(json['last_used'] as String? ?? '') ?? DateTime(2000),
      );
}

/// よく買う物の履歴の置き場所（テストで差し替えられるように分ける）。
/// 家族の履歴（サーバー）の写しと、端末の履歴をサーバーに合流させ終えたかを持つ。
abstract class QuickAddStorage {
  Future<String?> read();
  Future<void> write(String value);

  /// 端末の履歴を家族の履歴に合流させ終えたか（F-013）
  Future<bool> isImported();
  Future<void> markImported();

  /// 履歴と合流済みの印の両方を消す
  Future<void> clear();
}

class SharedPrefsQuickAddStorage implements QuickAddStorage {
  static const _key = 'quick_add_history';
  static const _importedKey = 'quick_add_imported';

  @override
  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(_key, value);

  @override
  Future<bool> isImported() async =>
      (await SharedPreferences.getInstance()).getBool(_importedKey) ?? false;

  @override
  Future<void> markImported() async =>
      (await SharedPreferences.getInstance()).setBool(_importedKey, true);

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    await prefs.remove(_importedKey);
  }
}

class MemoryQuickAddStorage implements QuickAddStorage {
  String? value;
  bool imported = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<bool> isImported() async => imported;
  @override
  Future<void> markImported() async => imported = true;
  @override
  Future<void> clear() async {
    value = null;
    imported = false;
  }
}

/// 家族で共有する「よく買う物」の API（F-013）。テストで差し替えられるように分ける
abstract class QuickAddRemote {
  Future<List<QuickAddTemplate>> fetch();

  /// 追加したことを覚える（回数 +1 はサーバーが行う）
  Future<QuickAddTemplate> record(QuickAddTemplate t);

  /// 内容をそのまま置く（取り消し用）
  Future<QuickAddTemplate> restore(QuickAddTemplate t);
  Future<void> forget(String name);

  /// 端末の履歴を合流させ、合流後の家族の一覧を返す
  Future<List<QuickAddTemplate>> import(List<QuickAddTemplate> local);
}

class ApiQuickAddRemote implements QuickAddRemote {
  ApiQuickAddRemote(this.api);
  final ApiClient api;

  @override
  Future<List<QuickAddTemplate>> fetch() async => _list(await api.fetchQuickAdds());

  @override
  Future<QuickAddTemplate> record(QuickAddTemplate t) async =>
      QuickAddTemplate.fromJson(await api.recordQuickAdd(t.toJson()));

  @override
  Future<QuickAddTemplate> restore(QuickAddTemplate t) async =>
      QuickAddTemplate.fromJson(await api.restoreQuickAdd(t.toJson()));

  @override
  Future<void> forget(String name) => api.forgetQuickAdd(name);

  @override
  Future<List<QuickAddTemplate>> import(List<QuickAddTemplate> local) async =>
      _list(await api.importQuickAdds([for (final t in local) t.toJson()]));

  static List<QuickAddTemplate> _list(List<dynamic> raw) =>
      [for (final e in raw) QuickAddTemplate.fromJson(e as Map<String, dynamic>)];
}

/// 家族が追加した食材の履歴から「よく買う物」を出す。
/// 履歴は家族で共有し（[remote]、F-013）、端末には写しを置く（電波が弱くても候補が出る）。
/// 家族を抜けたら端末の写しを消す。[remote] がない・古いサーバー（404）なら端末の中だけで覚える。
class QuickAddStore extends ChangeNotifier {
  QuickAddStore(this.storage, {this.remote});

  final QuickAddStorage storage;
  final QuickAddRemote? remote;

  /// 覚えておく最大件数（古い物から忘れる）
  static const maxEntries = 40;

  final Map<String, QuickAddTemplate> _byKey = {};
  bool _loaded = false;

  /// 端末の履歴を家族の履歴に合流させ終えたか。終わるまでは追加をサーバーに送らない（合流で二重に数えないため）
  bool _imported = false;

  /// サーバーが「よく買う物」の API を持っていない（古い版）
  bool _remoteUnsupported = false;
  Future<void>? _syncing;

  /// この端末で履歴を変えた回数。読み直しの途中に自分の操作があったら、
  /// 古い家族の一覧で上書きしないために比べる（F-033 で30秒ごとに読み直すようになったため）
  int _version = 0;

  /// 家族の履歴を使っているか
  bool get _shared => remote != null && !_remoteUnsupported && _imported;

  static String keyOf(String name) => name.trim().toLowerCase();

  /// 端末の写しを読み、家族の履歴で最新にする
  Future<void> load() async {
    if (!_loaded) {
      _loaded = true;
      try {
        _imported = await storage.isImported();
        final raw = await storage.read();
        if (raw != null) {
          for (final e in jsonDecode(raw) as List) {
            final t = QuickAddTemplate.fromJson(e as Map<String, dynamic>);
            _byKey[keyOf(t.name)] = t;
          }
          notifyListeners();
        }
      } catch (_) {
        // 壊れた履歴は捨てる（候補が出ないだけで、追加はできる）
        _byKey.clear();
      }
    }
    await refresh();
  }

  /// 家族の履歴を読み直す（ほかの家族が追加した物も候補に出る）。
  /// 初回は、この端末に残っている履歴を家族の履歴に合流させる。
  Future<void> refresh() {
    if (remote == null || _remoteUnsupported) return Future.value();
    return _syncing ??= _sync(remote!).whenComplete(() => _syncing = null);
  }

  Future<void> _sync(QuickAddRemote r) async {
    final version = _version;
    try {
      final List<QuickAddTemplate> list;
      if (_imported) {
        list = await r.fetch();
      } else {
        final local = _byKey.values.toList();
        list = local.isEmpty ? await r.fetch() : await r.import(local);
        _imported = true;
        await storage.markImported();
      }
      // 読み直しの途中に追加・取り消し・候補から外すがあったら、古い一覧で上書きしない（次の読み直しで最新になる）
      if (version != _version) return;
      // 中身が同じなら描き直さず、端末の写しも書き直さない
      String encode(Iterable<QuickAddTemplate> ts) => jsonEncode([for (final t in ts) t.toJson()]);
      if (encode(list) == encode(_byKey.values)) return;
      _byKey
        ..clear()
        ..addEntries(list.map((t) => MapEntry(keyOf(t.name), t)));
      _trim();
      await _save();
    } on ApiException catch (e) {
      // 古いサーバー（API がない）なら、これまでどおり端末の中だけで覚える
      if (e.statusCode == 404 || e.statusCode == 405) _remoteUnsupported = true;
    } catch (_) {
      // つながらないときは端末の写しで続ける（次の読み込みでやり直す）
    }
  }

  /// サーバーへの送信。失敗しても画面は止めない（次の読み込みで家族の履歴に戻る）
  Future<void> _push(Future<QuickAddTemplate?> Function(QuickAddRemote r) send) async {
    if (!_shared) return;
    try {
      final saved = await send(remote!);
      if (saved != null) {
        _byKey[keyOf(saved.name)] = saved;
        await _save();
      }
    } catch (_) {}
  }

  /// 追加した回数が多い順、同じなら最近の順
  List<QuickAddTemplate> suggestions({int limit = 8}) {
    final list = _byKey.values.toList()
      ..sort((a, b) {
        final c = b.count.compareTo(a.count);
        return c != 0 ? c : b.lastUsed.compareTo(a.lastUsed);
      });
    return list.take(limit).toList();
  }

  /// 覚えている物すべて（買い物リスト用）
  List<QuickAddTemplate> get all => suggestions(limit: maxEntries);

  /// 同じ名前（大文字小文字・前後の空白は区別しない）の履歴。追加画面で、家族が前に入れた内容を目安に使う（F-023）
  QuickAddTemplate? find(String name) => _byKey[keyOf(name)];

  /// 追加した内容を覚える。取り消し用に、覚える前の状態を返す（初めてなら null）。
  Future<QuickAddTemplate?> record(ItemInput input, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    final key = keyOf(input.name);
    if (key.isEmpty) return null;
    final previous = _byKey[key];
    final today = DateTime(at.year, at.month, at.day);
    final expiry = input.expiryDate;
    final expiryDays = expiry == null
        ? null
        : DateTime.utc(expiry.year, expiry.month, expiry.day)
            .difference(DateTime.utc(today.year, today.month, today.day))
            .inDays;
    _byKey[key] = QuickAddTemplate(
      name: input.name.trim(),
      category: input.category,
      quantity: input.quantity > 0 ? input.quantity : 1,
      unit: input.unit,
      location: input.location,
      // 過去の日付（期限切れの登録）は次回の目安にならないので覚えない
      expiryDays: (expiryDays == null || expiryDays < 0) ? null : expiryDays,
      count: (previous?.count ?? 0) + 1,
      lastUsed: at,
    );
    _trim();
    await _save();
    final recorded = _byKey[key]!;
    // 回数はサーバーで数える（ほかの家族の分も足された値が返る）
    await _push((r) => r.record(recorded));
    return previous;
  }

  /// [record] を取り消す（[previous] は record の戻り値）
  Future<void> undo(String name, QuickAddTemplate? previous) async {
    final key = keyOf(name);
    if (previous == null) {
      _byKey.remove(key);
    } else {
      _byKey[key] = previous;
    }
    await _save();
    await _push((r) async {
      if (previous == null) {
        await r.forget(name);
        return null;
      }
      return r.restore(previous);
    });
  }

  /// 候補から外す（家族みんなの候補から外れる）
  Future<void> forget(String name) async {
    _byKey.remove(keyOf(name));
    await _save();
    await _push((r) async {
      await r.forget(name);
      return null;
    });
  }

  /// 家族を抜けたとき（端末の写しだけ消す。家族の履歴は残る）
  Future<void> clear() async {
    _imported = false;
    _remoteUnsupported = false;
    if (_byKey.isEmpty) {
      await storage.clear();
      return;
    }
    _version++;
    _byKey.clear();
    await storage.clear();
    notifyListeners();
  }

  void _trim() {
    if (_byKey.length <= maxEntries) return;
    final oldest = _byKey.entries.toList()
      ..sort((a, b) => a.value.lastUsed.compareTo(b.value.lastUsed));
    for (final e in oldest.take(_byKey.length - maxEntries)) {
      _byKey.remove(e.key);
    }
  }

  Future<void> _save() async {
    _version++;
    notifyListeners();
    try {
      await storage.write(jsonEncode([for (final t in _byKey.values) t.toJson()]));
    } catch (_) {
      // 保存できなくても追加そのものは成功しているので、画面は止めない
    }
  }
}
