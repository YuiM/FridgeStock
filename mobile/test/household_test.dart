import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_screen_test.dart' hide main;

void main() {
  testWidgets('未参加なら最初の画面。家族を作ると在庫画面になり、トークンが保存される', (tester) async {
    final (backend, storage) = await pumpApp(tester, signedIn: false);
    expect(find.text('家族を作る'), findsWidgets);

    // 名前が空だと作れない
    await tester.tap(find.byKey(const ValueKey('create-household')));
    await tester.pump();
    expect(find.text('家族の名前を入力してください'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, '家族の名前'), '森家');
    await tester.tap(find.byKey(const ValueKey('create-household')));
    await tester.pumpAndSettle();

    expect(find.text('森家'), findsOneWidget, reason: 'AppBar に家族名');
    expect(find.textContaining('まだ食材がありません'), findsOneWidget);
    expect(storage.token, isNotNull);
    expect(backend.tokens, contains(storage.token));
  });

  testWidgets('招待コードで参加。間違ったコードはエラー', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (_, storage) = await pumpApp(tester, signedIn: false, setup: (b) => b.seed('卵'));

    final codeField = find.widgetWithText(TextField, '招待コード');
    await tester.enterText(codeField, 'zzzz-zzzz');
    await tester.tap(find.byKey(const ValueKey('join-household')));
    await tester.pumpAndSettle();
    expect(find.text('招待コードが正しくありません'), findsOneWidget);
    expect(storage.token, isNull);

    await tester.enterText(codeField, 'abcd-efgh');
    await tester.tap(find.byKey(const ValueKey('join-household')));
    await tester.pumpAndSettle();
    expect(find.text('卵'), findsOneWidget);
    expect(storage.token, isNotNull);
  });

  testWidgets('全角で打っても参加できる。かなが混ざると送らずに案内する（F-001）', (tester) async {
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (backend, storage) = await pumpApp(tester, signedIn: false, setup: (b) => b.seed('卵'));
    final codeField = find.widgetWithText(TextField, '招待コード');
    final join = find.byKey(const ValueKey('join-household'));

    // 日本語キーボードのまま「BA」を打つと「ば」になる。サーバーに送らない（回数制限を減らさない）
    await tester.enterText(codeField, 'ABCDEFGば');
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(find.textContaining('キーボードを「ABC」'), findsOneWidget);
    expect(storage.token, isNull);

    // 文字数が足りないときも送らない
    await tester.enterText(codeField, 'ABCD-EFG');
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(find.text('招待コードは8文字です（いま7文字）'), findsOneWidget);
    expect(backend.tokens, isEmpty);

    // 全角の英数字・長音記号は半角に直して送る
    await tester.enterText(codeField, 'ａｂｃｄーｅｆｇｈ');
    await tester.pump();
    expect(tester.widget<TextField>(codeField).controller!.text, 'ABCD-EFGH');
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(find.text('卵'), findsOneWidget);
    expect(storage.token, isNotNull);
  });

  testWidgets('家族画面で招待コードを見て作り直し、抜けると最初の画面に戻る', (tester) async {
    final (backend, storage) = await pumpApp(tester);
    await tester.tap(find.byTooltip('家族'));
    await tester.pumpAndSettle();

    expect(find.text('テスト家'), findsOneWidget);
    expect(find.text('ABCD-EFGH'), findsOneWidget);

    await tester.tap(find.text('招待コードを作り直す'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '作り直す'));
    await tester.pumpAndSettle();
    expect(find.text('WXYZ-2345'), findsOneWidget);

    // お知らせが出たままでも、下まで送れば「抜ける」が押せる
    expect(find.text('新しい招待コードを発行しました'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pumpAndSettle();
    await tester.tap(find.text('この端末で家族から抜ける'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '抜ける'));
    await tester.pumpAndSettle();

    expect(find.text('招待コードで参加'), findsOneWidget);
    expect(storage.token, isNull);
    expect(backend.tokens, isEmpty);
  });

  testWidgets('家族画面に、この7日の記録が出る（F-024）', (tester) async {
    await pumpApp(tester, setup: (b) {
      b.activity = {
        'days': 7,
        'today': '2027-01-02',
        'active_days': ['2026-12-27', '2026-12-31', '2027-01-02'],
        'added': 5,
        'discarded': 1,
        'discarded_before': 3,
      };
    });
    await tester.tap(find.byTooltip('家族'));
    await tester.pumpAndSettle();

    expect(find.text('この7日の記録'), findsOneWidget);
    // 年をまたいでも7日分（12/27〜1/2）が並び、記録のある日だけに印が付く
    for (final day in ['active-12-27', 'quiet-12-28', 'quiet-12-30', 'active-12-31', 'quiet-1-1', 'active-1-2']) {
      expect(find.byKey(ValueKey(day)), findsOneWidget, reason: day);
    }
    expect(find.text('追加した物：5品'), findsOneWidget);
    expect(find.text('捨てた物：1回（その前の7日は3回）'), findsOneWidget);
    expect(
      find.bySemanticsLabel('記録のある日：2026/12/27(日)、2026/12/31(木)、2027/1/2(土)'),
      findsOneWidget,
    );
  });

  testWidgets('記録がまだない・読めないときも、招待コードは使える（F-024）', (tester) async {
    final (backend, _) = await pumpApp(tester, setup: (b) {
      b.activity = null;
      b.discards = [
        {'id': 'd1', 'name': '豆腐', 'quantity': 1, 'unit': '丁', 'discarded_at': '2026-12-28T03:00:00Z'},
      ];
    });
    await tester.tap(find.byTooltip('家族'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-failed')), findsOneWidget);
    expect(find.text('ABCD-EFGH'), findsOneWidget);
    // 記録だけ読めなくても、捨てた物は出す
    expect(find.text('この30日で捨てた物：1回（豆腐）'), findsOneWidget);

    backend.activity = FakeBackend().activity;
    await tester.tap(find.text('再読み込み'));
    await tester.pumpAndSettle();
    expect(find.text('まだありません。食材を追加すると、その日に印が付きます。'), findsOneWidget);
    expect(find.byKey(const ValueKey('activity-failed')), findsNothing);
    expect(find.text('この30日で捨てた物：1回（豆腐）'), findsOneWidget);
  });

  testWidgets('捨てた物だけ読めなくても、この7日の記録は出る（F-024）', (tester) async {
    await pumpApp(tester, setup: (b) {
      b.discards = null;
      b.activity = {...b.activity!, 'active_days': ['2026-12-29'], 'added': 2};
    });
    await tester.tap(find.byTooltip('家族'));
    await tester.pumpAndSettle();
    expect(find.text('追加した物：2品'), findsOneWidget);
    expect(find.byKey(const ValueKey('discard-summary')), findsNothing);
  });

  testWidgets('幅360px・文字2倍でも、この7日の記録がはみ出さない（F-024）', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, setup: (b) => b.activity = {...b.activity!, 'active_days': ['2026-12-29'], 'added': 12});
    await tester.tap(find.byTooltip('家族'));
    await tester.pumpAndSettle();
    expect(find.text('追加した物：12品'), findsOneWidget);
    // 「今日」の印だけ高さがずれない
    expect(
      tester.getCenter(find.byKey(const ValueKey('active-12-29'))).dy,
      tester.getCenter(find.byKey(const ValueKey('quiet-12-28'))).dy,
    );
    // 招待コードは1行のまま、カードの幅に収まる（F-055）
    final code = tester.getRect(find.byKey(const ValueKey('invite-code')));
    expect(code.width, lessThanOrEqualTo(360 - 64));
    expect(code.height, lessThan(80));
    expect(tester.takeException(), isNull);
  });

  testWidgets('参加が取り消されていたら（401）最初の画面に戻る', (tester) async {
    final (backend, storage) = await pumpApp(tester);
    expect(find.text('テスト家'), findsOneWidget);

    backend.tokens.clear(); // 別の端末から取り消された想定
    await tester.fling(find.byType(CustomScrollView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();

    expect(find.text('招待コードで参加'), findsOneWidget);
    expect(storage.token, isNull);
  });
}
