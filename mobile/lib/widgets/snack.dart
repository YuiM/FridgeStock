import 'package:material_ui/material_ui.dart';

/// 「取り消す」付きのお知らせを出しておく時間。濡れた手でも押せる長さにしつつ、
/// 何分も後に下の方を押して前の操作を取り消してしまわないように消す（F-022）。
const snackDuration = Duration(seconds: 6);

/// お知らせ（スナックバー）を出す。前のお知らせは消してから出す。
///
/// Flutter 3.50 では action 付きの SnackBar が既定で出たままになる（`persist` の既定が
/// `action != null`）ので、`persist: false` と表示時間を必ず付ける。
void showAppSnack(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(buildAppSnack(message, action: action));
}

SnackBar buildAppSnack(String message, {SnackBarAction? action}) => SnackBar(
      content: Text(message),
      action: action,
      persist: false,
      duration: snackDuration,
    );
