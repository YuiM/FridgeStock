import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
        'last_used': lastUsed.toIso8601String(),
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

/// よく買う物の履歴の置き場所（テストで差し替えられるように分ける）
abstract class QuickAddStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SharedPrefsQuickAddStorage implements QuickAddStorage {
  static const _key = 'quick_add_history';

  @override
  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> write(String value) async =>
      (await SharedPreferences.getInstance()).setString(_key, value);

  @override
  Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);
}

class MemoryQuickAddStorage implements QuickAddStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> clear() async => value = null;
}

/// この端末で追加した食材の履歴から「よく買う物」を出す。
/// 履歴は端末の中だけに置く（家族を抜けたら消す）。
class QuickAddStore extends ChangeNotifier {
  QuickAddStore(this.storage);

  final QuickAddStorage storage;

  /// 覚えておく最大件数（古い物から忘れる）
  static const maxEntries = 40;

  final Map<String, QuickAddTemplate> _byKey = {};
  bool _loaded = false;

  static String keyOf(String name) => name.trim().toLowerCase();

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await storage.read();
      if (raw == null) return;
      for (final e in jsonDecode(raw) as List) {
        final t = QuickAddTemplate.fromJson(e as Map<String, dynamic>);
        _byKey[keyOf(t.name)] = t;
      }
      notifyListeners();
    } catch (_) {
      // 壊れた履歴は捨てる（候補が出ないだけで、追加はできる）
      _byKey.clear();
    }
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
  }

  /// 候補から外す
  Future<void> forget(String name) async {
    _byKey.remove(keyOf(name));
    await _save();
  }

  /// 家族を抜けたとき
  Future<void> clear() async {
    if (_byKey.isEmpty) {
      await storage.clear();
      return;
    }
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
    notifyListeners();
    try {
      await storage.write(jsonEncode([for (final t in _byKey.values) t.toJson()]));
    } catch (_) {
      // 保存できなくても追加そのものは成功しているので、画面は止めない
    }
  }
}
