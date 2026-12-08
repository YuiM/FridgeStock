import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../state/session_store.dart';

/// 最初の画面: 家族を作る or 招待コードで参加する
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.session});

  final SessionStore session;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    try {
      await action();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _create() {
    if (_name.text.trim().isEmpty) {
      _showSnack('家族の名前を入力してください');
      return;
    }
    _run(() => widget.session.create(_name.text));
  }

  void _join() {
    final code = normalizeInviteCodeInput(_code.text);
    if (code.isEmpty) {
      _showSnack('招待コードを入力してください');
      return;
    }
    // かな・漢字が混ざったまま送ると「間違い」に数えられ、5回で15分参加できなくなる。送る前に止める
    if (!RegExp(r'^[0-9A-Z]+$').hasMatch(code)) {
      _showSnack('招待コードは英数字です。キーボードを「ABC」（英字）に切り替えて入力してください');
      return;
    }
    if (code.length != 8) {
      _showSnack('招待コードは8文字です（いま${code.length}文字）');
      return;
    }
    _run(() => widget.session.join(code));
  }

  // 前の案内が残っていると次の案内が出るまで待たされるので、入れ替える
  void _showSnack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            const Text('🧊', textAlign: TextAlign.center, style: TextStyle(fontSize: 56)),
            const SizedBox(height: 8),
            Text('FridgeStock', textAlign: TextAlign.center, style: textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(
              '冷蔵庫の在庫を家族で共有します。\nはじめに家族を作るか、\n招待コードで参加してください。',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 32),
            _Section(
              title: '家族を作る',
              description: '作ると招待コードが発行されます。家族にコードを伝えて参加してもらいましょう。',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '家族の名前', hintText: '例: 森家'),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _create(),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const ValueKey('create-household'),
                    onPressed: _busy ? null : _create,
                    child: const Text('家族を作る'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _Section(
              title: '招待コードで参加',
              description: '家族から受け取った 8 文字のコードを入力します。',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _code,
                    decoration: const InputDecoration(labelText: '招待コード', hintText: 'XXXX-XXXX'),
                    // 英数キーボードを出し、変換・予測を使わない。
                    // Web（iPhone の Safari）では visiblePassword でもかな入力のままなので、
                    // 英字キーボードしか出ない url を使う（F-001）
                    keyboardType: kIsWeb ? TextInputType.url : TextInputType.visiblePassword,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    inputFormatters: [
                      // かなを黙って消すと、足りないコードを送ってしまう。残して「参加する」で案内する
                      _InviteCodeFormatter(),
                      LengthLimitingTextInputFormatter(12),
                    ],
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _join(),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    key: const ValueKey('join-household'),
                    onPressed: _busy ? null : _join,
                    child: const Text('参加する'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.description, required this.child});

  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(description, style: textTheme.bodySmall),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// 全角英数字・全角ハイフンを半角に、英字を大文字にする（例: "ａｂ１２－３" → "AB12-3"）
String toHalfWidthUpper(String input) {
  final buf = StringBuffer();
  for (final r in input.runes) {
    if (r >= 0xFF01 && r <= 0xFF5E) {
      buf.writeCharCode(r - 0xFEE0); // 全角 ASCII
    } else if (r == 0x3000) {
      buf.write(' ');
    } else if (r == 0x2010 || r == 0x2012 || r == 0x2013 || r == 0x2014 || r == 0x2212 || r == 0x30FC) {
      buf.write('-'); // ‐ ‒ – — − ー
    } else {
      buf.writeCharCode(r);
    }
  }
  return buf.toString().toUpperCase();
}

/// 送る前の招待コード: 半角・大文字にして、区切り（ハイフン・空白）を除く
String normalizeInviteCodeInput(String input) =>
    toHalfWidthUpper(input).replaceAll(RegExp(r'[\s\-]'), '');

class _InviteCodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    // 変換中（下線つきの未確定文字）は書き換えない。確定してから直す
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) return newValue;
    final text = toHalfWidthUpper(newValue.text);
    if (text == newValue.text) return newValue;
    return newValue.copyWith(text: text);
  }
}
