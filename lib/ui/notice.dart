// 💡 画面の下に出す短い知らせ（「保存しました」「◯◯できませんでした」）。画面からは showNotice だけを使う。
//   ⚠️ SnackBar を直接使わない: 下から出るシート・ダイアログの後ろに出るので、シートの中で起きた失敗が見えない。
//     本物のアプリでは NoticeHost（MaterialApp.builder の中＝Navigator の上）が受け取って、いちばん上に出す。
//     NoticeHost の無いところ（画面 1 つだけのテスト）では、SnackBar で出す
import 'package:flutter/material.dart';

/// 知らせを出しておく時間。失敗など、読むのに時間がかかる長い文は長めに出す
Duration noticeDuration(String message) => Duration(seconds: message.length > 30 ? 7 : 4);

typedef NoticeSink = void Function(String message, {String? actionLabel, VoidCallback? onAction});

/// いちばん上に出す場所（NoticeHost）への入口
class NoticeScope extends InheritedWidget {
  const NoticeScope({super.key, required this.show, required super.child});

  final NoticeSink show;

  @override
  bool updateShouldNotify(NoticeScope old) => false; // 入口は変わらない（作り直さない）
}

/// 知らせの出し先。💡 画面を閉じた後に出すときは、閉じる前にこれを受け取っておく（context が使えなくなるため）
NoticeSink noticesOf(BuildContext context) {
  final scope = context.getInheritedWidgetOfExactType<NoticeScope>();
  if (scope != null) return scope.show;
  final messenger = ScaffoldMessenger.of(context);
  // 💡 前の一言は消してから出す（実行中の「取得中...」などを残さない）
  return (message, {actionLabel, onAction}) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      duration: noticeDuration(message),
      action: actionLabel == null ? null : SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
    ));
}

void showNotice(BuildContext context, String message, {String? actionLabel, VoidCallback? onAction}) =>
    noticesOf(context)(message, actionLabel: actionLabel, onAction: onAction);
