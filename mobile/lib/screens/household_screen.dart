import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../state/session_store.dart';

/// 家族の情報: 招待コードの共有・作り直し、この端末で抜ける
class HouseholdScreen extends StatefulWidget {
  const HouseholdScreen({super.key, required this.session});

  final SessionStore session;

  @override
  State<HouseholdScreen> createState() => _HouseholdScreenState();
}

class _HouseholdScreenState extends State<HouseholdScreen> {
  SessionStore get session => widget.session;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // 参加端末数などを最新に
    session.refreshHousehold().catchError((_) {});
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (done != null) _snack(done);
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<bool> _confirm(String title, String body, String ok) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('キャンセル')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    _snack('招待コードをコピーしました');
  }

  Future<void> _regenerate() async {
    final ok = await _confirm(
      '招待コードを作り直しますか？',
      '今のコードでは参加できなくなります。すでに参加している端末はそのまま使えます。',
      '作り直す',
    );
    if (ok) await _run(session.regenerateInviteCode, done: '新しい招待コードを発行しました');
  }

  Future<void> _leave() async {
    final ok = await _confirm(
      'この端末で家族から抜けますか？',
      '在庫データは家族のもとに残ります。もう一度参加するには招待コードが必要です。',
      '抜ける',
    );
    if (!ok) return;
    await _run(session.leave);
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('家族')),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final hh = session.household;
          if (hh == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(hh.name, style: textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text('参加している端末: ${hh.deviceCount}台', style: textTheme.bodyMedium),
              const SizedBox(height: 24),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text('招待コード', style: textTheme.labelLarge),
                      const SizedBox(height: 8),
                      SelectableText(
                        hh.inviteCode,
                        key: const ValueKey('invite-code'),
                        style: textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 4,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '家族のアプリで「招待コードで参加」を選び、このコードを入力してもらいます。',
                        textAlign: TextAlign.center,
                        style: textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: () => _copy(hh.inviteCode),
                        icon: const Icon(Icons.copy),
                        label: const Text('コピー'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('招待コードを作り直す'),
                subtitle: const Text('コードが知られたくない人に伝わったときに'),
                enabled: !_busy,
                onTap: _regenerate,
              ),
              ListTile(
                leading: Icon(Icons.logout, color: scheme.error),
                title: Text('この端末で家族から抜ける', style: TextStyle(color: scheme.error)),
                enabled: !_busy,
                onTap: _leave,
              ),
            ],
          );
        },
      ),
    );
  }
}
