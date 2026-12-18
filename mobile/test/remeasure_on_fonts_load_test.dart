import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fridgestock/widgets/remeasure_on_fonts_load.dart';
import 'package:material_ui/material_ui.dart';

/// エンジンが「フォントが変わった」と知らせてきたときと同じメッセージを送る
Future<void> sendFontsChange(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.system.name,
    SystemChannels.system.codec.encodeMessage(<String, Object?>{'type': 'fontsChange'}),
    (_) {},
  );
  await tester.pump();
}

void main() {
  // F-008：ブラウザ版で日本語のフォントがあとから届くと、チップの幅が豆腐（□）のときのまま残る。
  // フォントが届いたら、チップの文字の部品を作り直して測り直す
  testWidgets('フォントが届いたら、中のチップの文字の部品を作り直す', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RemeasureOnFontsLoad(
          child: ActionChip(label: const Text('すべて'), onPressed: () {}),
        ),
      ),
    ));
    final before = tester.renderObject(find.text('すべて'));

    await sendFontsChange(tester);

    final after = tester.renderObject(find.text('すべて'));
    expect(identical(before, after), isFalse, reason: '測りの控えを捨てるため、文字の部品を作り直す');
    expect(find.text('すべて'), findsOneWidget);
  });

  testWidgets('フォントの知らせがなければ作り直さない', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RemeasureOnFontsLoad(
          child: ActionChip(label: const Text('冷蔵'), onPressed: () {}),
        ),
      ),
    ));
    final before = tester.renderObject(find.text('冷蔵'));
    await tester.pump(const Duration(seconds: 1));
    expect(identical(before, tester.renderObject(find.text('冷蔵'))), isTrue);
  });

  testWidgets('画面から外れたあとに知らせが来ても落ちない', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RemeasureOnFontsLoad(child: ActionChip(label: const Text('卵'), onPressed: () {})),
      ),
    ));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await sendFontsChange(tester);
    expect(tester.takeException(), isNull);
  });
}
