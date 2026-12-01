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
    if (_code.text.trim().isEmpty) {
      _showSnack('招待コードを入力してください');
      return;
    }
    _run(() => widget.session.join(_code.text));
  }

  void _showSnack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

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
                    // 英数キーボードを出し、変換・予測を使わない
                    keyboardType: TextInputType.visiblePassword,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Za-z\- ]')),
                      _UpperCaseFormatter(),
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

class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
