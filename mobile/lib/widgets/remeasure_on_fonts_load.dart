import 'package:material_ui/material_ui.dart';

/// フォントが届いたら、中身を作り直して文字の幅を測り直す（F-008）。
///
/// ブラウザ版（Flutter Web）は日本語の字形をあとから Noto のフォントで読み込む。読み込む前の文字は
/// 豆腐（□）の幅で測られる。チップはラベルの幅を「控えの測り」（RenderParagraph の intrinsics 用の
/// TextPainter）で決めるが、Flutter はフォントが届いても表示用の測りしかやり直さず、控えは豆腐の幅のまま
/// 残る。そのためチップの文字が「すべて」→「す」のように切れたままになる。
///
/// フォントが届くとエンジンが知らせてくる（[PaintingBinding.systemFonts]）ので、そのたびに key を変えて
/// 中身の部品を作り直し、控えの測りも新しくする。中身は状態を持たない部品（チップなど）にだけ使う。
class RemeasureOnFontsLoad extends StatefulWidget {
  const RemeasureOnFontsLoad({super.key, required this.child});

  final Widget child;

  @override
  State<RemeasureOnFontsLoad> createState() => _RemeasureOnFontsLoadState();
}

class _RemeasureOnFontsLoadState extends State<RemeasureOnFontsLoad> {
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  void _fontsChanged() {
    if (mounted) setState(() => _generation++);
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: ValueKey(_generation), child: widget.child);
}
