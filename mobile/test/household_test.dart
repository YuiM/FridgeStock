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

    await tester.tap(find.text('この端末で家族から抜ける'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '抜ける'));
    await tester.pumpAndSettle();

    expect(find.text('招待コードで参加'), findsOneWidget);
    expect(storage.token, isNull);
    expect(backend.tokens, isEmpty);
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
