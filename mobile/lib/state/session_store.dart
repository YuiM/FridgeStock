import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/household.dart';

/// 端末に保存する家族トークンの置き場所（テストで差し替えられるように分ける）
abstract class TokenStorage {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

class SharedPrefsTokenStorage implements TokenStorage {
  static const _key = 'household_token';

  @override
  Future<String?> read() async => (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> write(String token) async =>
      (await SharedPreferences.getInstance()).setString(_key, token);

  @override
  Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);
}

enum SessionStatus { loading, signedOut, signedIn }

/// この端末がどの家族に参加しているか
class SessionStore extends ChangeNotifier {
  SessionStore(this.api, this.storage);

  final ApiClient api;
  final TokenStorage storage;

  SessionStatus status = SessionStatus.loading;
  Household? household;

  /// 起動時に保存済みトークンを読み込む
  Future<void> init() async {
    final token = await storage.read();
    if (token == null) {
      _setSignedOut();
      return;
    }
    api.token = token;
    status = SessionStatus.signedIn;
    notifyListeners();
    // 家族情報は取れなくても在庫画面は開く（オフライン時など）。401 なら抜ける
    try {
      household = await api.fetchHousehold();
      notifyListeners();
    } on ApiException catch (e) {
      if (e.isUnauthorized) await signOutLocally();
    }
  }

  Future<void> create(String name) => _start(() => api.createHousehold(name.trim()));

  Future<void> join(String code) => _start(() => api.joinHousehold(code.trim()));

  Future<void> refreshHousehold() async {
    household = await api.fetchHousehold();
    notifyListeners();
  }

  Future<void> regenerateInviteCode() async {
    household = await api.regenerateInviteCode();
    notifyListeners();
  }

  /// サーバー上でもこの端末の参加を取り消す
  Future<void> leave() async {
    try {
      await api.leaveHousehold();
    } on ApiException catch (e) {
      if (!e.isUnauthorized) rethrow;
    }
    await signOutLocally();
  }

  /// 401 を受けたときなど、端末側の情報だけ消す
  Future<void> signOutLocally() async {
    await storage.clear();
    _setSignedOut();
  }

  Future<void> _start(Future<HouseholdSession> Function() request) async {
    final session = await request();
    api.token = session.token;
    await storage.write(session.token);
    household = session.household;
    status = SessionStatus.signedIn;
    notifyListeners();
  }

  void _setSignedOut() {
    api.token = null;
    household = null;
    status = SessionStatus.signedOut;
    notifyListeners();
  }
}
