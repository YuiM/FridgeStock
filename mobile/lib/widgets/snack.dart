import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 「取り消す」付きのお知らせを出しておく時間。濡れた手でも押せる長さにしつつ、
/// 何分も後に下の方を押して前の操作を取り消してしまわないように消す（F-022）。
const snackDuration = Duration(seconds: 6);

/// お知らせが消え始めてから、同じ場所へのタップを受け流す時間（F-047）。
/// 消える動き（250ms）の途中で「取り消す」が先に縮んでなくなるので、消え始めから数え、消えたあとも1秒は受け流す
const snackGuardDuration = Duration(milliseconds: 1250);

/// 「取り消す」付きのお知らせが消え始めたときに、その高さを知らせる
final _snackLeaving = _SnackLeaving();

class _SnackLeaving extends ChangeNotifier {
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
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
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
      if (action == null || c == null || !c.mounted) return;
      final snack = c.findAncestorStateOfType<State<SnackBar>>();
      final height = snack?.context.size?.height ?? 0;
      final animation = snack?.widget.animation;
      if (animation == null || height == 0) return;
      late final AnimationStatusListener onStatus;
      onStatus = (status) {
        if (status != AnimationStatus.reverse && status != AnimationStatus.dismissed) return;
        animation.removeStatusListener(onStatus);
        _snackLeaving.fire(height);
      };
      animation.addStatusListener(onStatus);
    },
  ));
}

/// 「取り消す」が消えるあいだと消えた直後だけ、それがあった場所（[child] の下の端）のタップを受け流す（F-047）。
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
    _snackLeaving.addListener(_onLeaving);
  }

  @override
  void dispose() {
    _snackLeaving.removeListener(_onLeaving);
    _timer?.cancel();
    super.dispose();
  }

  void _onLeaving() {
    setState(() => _height = _snackLeaving.height);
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
