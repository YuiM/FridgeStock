// 実機・デスクトップで画面を通しで確認する E2E テスト（動いている backend を使う）。
//
// 使い方（.claude/skills/fridgestock-app-verify を参照）:
//   flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=1
//   flutter test integration_test/screens_test.dart -d macos --dart-define=PHASE=2
// PHASE=1 と 2 は別プロセスで起動するので、2 で「再起動しても参加したまま」を確かめられる。
// スクリーンショットはアプリ自身が書き出す（画面収録の権限がなくても撮れる）。
// 保存先は "SHOT <path>" としてログに出る。macOS では
// ~/Library/Containers/com.fridgestock.fridgestock/Data/tmp/fridgestock-shots/
//
// 確認用の家族は最後に DELETE /api/household で消すので開発 DB に残らない。
// 既存の在庫（49BA-1588）の招待コードは作り直さない。間違った招待コードは送らない。
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fridgestock/api/api_client.dart';
import 'package:fridgestock/main.dart' as app;
import 'package:fridgestock/widgets/item_tile.dart';

const phase = String.fromEnvironment('PHASE');
const existingCode = String.fromEnvironment('EXISTING_CODE', defaultValue: '49BA-1588');
const familyName = 'E2E確認家族';
const memberTokenKey = 'e2e_member_token';

Future<void> pumpUntil(WidgetTester t, Finder f, {int seconds = 15}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 200));
    if (f.evaluate().isNotEmpty) return;
  }
  throw TestFailure('timeout waiting for $f');
}

/// 画面遷移のアニメーションが終わるのを待つ（読み込み中の表示があると pumpAndSettle は終わらない）
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> shot(WidgetTester t, String name) async {
  await settle(t);
  final rv = t.binding.renderViews.first;
  final layer = rv.debugLayer! as OffsetLayer;
  await t.runAsync(() async {
    final img = await layer.toImage(Offset.zero & rv.flutterView.physicalSize);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('${Directory.systemTemp.path}/fridgestock-shots')
      ..createSync(recursive: true);
    final f = File('${dir.path}/$name.png')..writeAsBytesSync(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('SHOT ${f.path}');
  });
}

void check(String m) {
  // ignore: avoid_print
  print('CHECK $m');
}

String inviteCode(WidgetTester t) =>
    (t.widget(find.byKey(const ValueKey('invite-code'))) as SelectableText).data!;

Future<void> addItem(WidgetTester t, String name, {String? location}) async {
  await t.tap(find.text('追加'));
  await pumpUntil(t, find.byKey(const ValueKey('save-button')));
  await settle(t);
  await t.enterText(find.widgetWithText(TextFormField, '名前'), name);
  if (location != null) {
    await t.tap(find
        .descendant(of: find.byWidgetPredicate((w) => w is SegmentedButton), matching: find.text(location))
        .first);
  }
  await t.tap(find.byKey(const ValueKey('save-button')));
  await pumpUntil(t, find.widgetWithText(ItemTile, name));
  await settle(t);
  await settle(t);
}

Future<void> leaveViaUi(WidgetTester t) async {
  await t.tap(find.byTooltip('家族'));
  await pumpUntil(t, find.text('この端末で家族から抜ける'));
  await settle(t);
  await t.tap(find.text('この端末で家族から抜ける'));
  await pumpUntil(t, find.widgetWithText(FilledButton, '抜ける'));
  await t.tap(find.widgetWithText(FilledButton, '抜ける'));
  await pumpUntil(t, find.byKey(const ValueKey('create-household')));
  await settle(t);
}

/// テストの外から API を呼ぶ（もう 1 台の端末の代わり・後片付け）
Future<http.Response> api(WidgetTester t, String method, String path, {String? token, Object? body}) async {
  final res = await t.runAsync(() async {
    final req = http.Request(method, Uri.parse('${defaultBaseUrl()}$path'));
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    return http.Response.fromStream(await req.send());
  });
  return res!;
}

Future<SharedPreferences> prefs(WidgetTester t) async =>
    (await t.runAsync(SharedPreferences.getInstance))!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('画面の通し確認 PHASE=$phase', (t) async {
    app.main();
    final isHome = find.byTooltip('家族');
    final isOnboarding = find.byKey(const ValueKey('create-household'));

    if (phase == '1') {
      // 前回の確認が途中で止まって家族に入ったままなら、抜けてから始める
      await pumpUntil(t, find.byWidgetPredicate(
          (w) => w.key == const ValueKey('create-household') || (w is Tooltip && w.message == '家族')));
      if (isHome.evaluate().isNotEmpty) {
        await leaveViaUi(t);
        check('前回の家族から抜けた（その家族は開発 DB に残るので必要なら片付ける）');
      }
      await shot(t, '01_onboarding');
      check('はじめに画面');

      await t.enterText(find.widgetWithText(TextField, '家族の名前'), familyName);
      await t.tap(isOnboarding);
      await pumpUntil(t, find.textContaining('まだ食材がありません'));
      expect(find.text(familyName), findsOneWidget);
      await shot(t, '02_home_empty');
      check('家族を作る');

      await addItem(t, '牛乳');
      await addItem(t, '冷凍餃子', location: '冷凍');
      await shot(t, '03_home_items');
      check('食材の追加');

      await t.tap(find.text('牛乳'));
      await pumpUntil(t, find.text('保存'));
      await settle(t);
      await t.enterText(find.widgetWithText(TextFormField, '数量'), '3');
      await shot(t, '04_edit_form');
      await t.tap(find.byKey(const ValueKey('save-button')));
      await pumpUntil(t, find.textContaining(RegExp(r'3\S*　冷蔵')));
      await settle(t);
      await settle(t);
      check('編集（数量 3）');

      await t.tap(find.descendant(of: find.widgetWithText(ItemTile, '牛乳'), matching: find.text('使った')));
      await pumpUntil(t, find.textContaining(RegExp(r'2\S*　冷蔵')));
      await shot(t, '05_consumed');
      check('使った（3 → 2）');

      await t.tap(find.widgetWithText(ChoiceChip, '冷凍'));
      await pumpUntil(t, find.widgetWithText(ItemTile, '冷凍餃子'));
      for (var i = 0; i < 20 && find.widgetWithText(ItemTile, '牛乳').evaluate().isNotEmpty; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(find.widgetWithText(ItemTile, '牛乳'), findsNothing);
      await shot(t, '06_filter_freezer');
      check('絞り込み（冷凍）');
      await t.tap(find.widgetWithText(ChoiceChip, 'すべて'));
      await pumpUntil(t, find.widgetWithText(ItemTile, '牛乳'));

      await t.tap(isHome);
      await pumpUntil(t, find.byKey(const ValueKey('invite-code')));
      await settle(t);
      final code1 = inviteCode(t);
      await shot(t, '07_household');
      check('招待コード表示 $code1');

      await t.tap(find.text('コピー'));
      await pumpUntil(t, find.text('招待コードをコピーしました'));
      final clip = await t.runAsync(() => Clipboard.getData(Clipboard.kTextPlain));
      expect(clip?.text, code1);
      check('コピー');

      await t.tap(find.text('招待コードを作り直す'));
      await pumpUntil(t, find.widgetWithText(FilledButton, '作り直す'));
      await shot(t, '08_regenerate_dialog');
      await t.tap(find.widgetWithText(FilledButton, '作り直す'));
      await pumpUntil(t, find.text('新しい招待コードを発行しました'));
      final code2 = inviteCode(t);
      expect(code2, isNot(code1));
      await shot(t, '09_regenerated');
      check('作り直し $code1 → $code2');

      // もう 1 台の端末として新しいコードで参加しておく（PHASE=2 の後片付けに使う）
      final res = await api(t, 'POST', '/api/households/join', body: {'invite_code': code2});
      expect(res.statusCode, 200, reason: res.body);
      final member = (jsonDecode(res.body) as Map<String, dynamic>)['token'] as String;
      await (await prefs(t)).setString(memberTokenKey, member);
      check('新しいコードで別の端末が参加できる');
    } else if (phase == '2') {
      await pumpUntil(t, find.widgetWithText(ItemTile, '牛乳'));
      expect(find.text(familyName), findsOneWidget);
      await shot(t, '10_after_restart');
      check('再起動しても参加したまま');

      await leaveViaUi(t);
      await shot(t, '11_after_leave');
      check('抜けるとはじめに画面');

      // 確認用の家族を消す（もう 1 台の端末のトークンで）
      final p = await prefs(t);
      final member = p.getString(memberTokenKey);
      if (member != null) {
        final res = await api(t, 'DELETE', '/api/household', token: member);
        expect(res.statusCode, 204, reason: res.body);
        await p.remove(memberTokenKey);
        check('確認用の家族を削除');
      }

      await t.enterText(find.widgetWithText(TextField, '招待コード'), existingCode);
      await t.tap(find.byKey(const ValueKey('join-household')));
      await pumpUntil(t, find.byType(ItemTile));
      await settle(t);
      final title = (t.widget(find.descendant(of: find.byType(AppBar), matching: find.byType(Text)).first) as Text).data;
      final n = find.byType(ItemTile).evaluate().length;
      await shot(t, '12_joined_existing');
      check('$existingCode で参加: $title（見えている食材 $n 件）');

      await leaveViaUi(t);
      check('既存の家族から抜けた');
    } else {
      fail('--dart-define=PHASE=1 または 2 を指定してください');
    }
  });
}
