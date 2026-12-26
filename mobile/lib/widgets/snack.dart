import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 「取り消す」付きのお知らせを出しておく時間。濡れた手でも押せる長さにしつつ、
/// 何分も後に下の方を押して前の操作を取り消してしまわないように消す（F-022）。
const snackDuration = Duration(seconds: 6);

/// お知らせが時間で消えたあと、同じ場所へのタップを受け流す時間（F-047）
const snackGuardDuration = Duration(seconds: 1);

/// 「取り消す」付きのお知らせが時間で消えたときに、その高さを知らせる
final _snackExpired = _SnackExpired();

class _SnackExpired extends ChangeNotifier {
  double height = 0;

  void fire(double h) {
    height = h;
    notifyListeners();
  }
}

/// お知らせ（スナックバー）を出す。前のお知らせは消してから出す。
///
/// Flutter 3.50 では action 付きの SnackBar が既定で出たままになる（`persist` の既定が
/// `action != null`）ので、`persist: false` と表示時間を必ず付ける。
void showAppSnack(BuildContext context, String message, {SnackBarAction? action}) {
  BuildContext? inside;
  var height = 0.0;
  final controller = (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(
    content: Builder(builder: (c) {
      inside = c;
      return Text(message);
    }),
    action: action,
    persist: false,
    duration: snackDuration,
    // 出そろったところで高さを測る（文の長さや文字の大きさで変わるため）
    onVisible: () {
      final c = inside;
      if (c == null || !c.mounted) return;
      height = c.findAncestorStateOfType<State<SnackBar>>()?.context.size?.height ?? 0;
    },
  ));
  if (action == null) return;
  controller.closed.then((reason) {
    if (reason == SnackBarClosedReason.timeout && height > 0) _snackExpired.fire(height);
  });
}

/// 「取り消す」が時間で消えた直後だけ、それがあった場所（[child] の下の端）のタップを受け流す（F-047）。
/// 消えるのと同時に「取り消す」を押すと、その下の行の「使った」などを押してしまうため
class SnackTapGuard extends StatefulWidget {
  const SnackTapGuard({super.key, required this.child});

  final Widget child;

  @override
  State<SnackTapGuard> createState() => _SnackTapGuardState();
}

class _SnackTapGuardState extends State<SnackTapGuard> {
  double _height = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _snackExpired.addListener(_onExpired);
  }

  @override
  void dispose() {
    _snackExpired.removeListener(_onExpired);
    _timer?.cancel();
    super.dispose();
  }

  void _onExpired() {
    setState(() => _height = _snackExpired.height);
    _timer?.cancel();
    _timer = Timer(snackGuardDuration, () => setState(() => _height = 0));
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (_height > 0)
          Positioned(
            key: const ValueKey('snack-guard'),
            left: 0,
            right: 0,
            bottom: 0,
            height: _height,
            child: const Listener(behavior: HitTestBehavior.opaque),
          ),
      ],
    );
  }
}
