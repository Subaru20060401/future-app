import 'package:flutter/material.dart';

/// 見るだけの画面（入力欄が無い）の印。開いていても、ドライブの自動の取り込みを待たせない。
/// ⚠️ 画面の名前（RouteSettings.name）は使わない（ブラウザでは URL に出て、読み直したときに開けない画面になる）
class ViewOnly {
  const ViewOnly._();
}

/// 見るだけの画面へ移る。⚠️ 入力・確認のある画面には使わない（入力の途中で中身が入れ替わりうる）
Route<T> viewRoute<T>(WidgetBuilder builder) =>
    MaterialPageRoute<T>(builder: builder, settings: const RouteSettings(arguments: ViewOnly._()));

bool isViewOnly(Route<dynamic> route) => route.settings.arguments is ViewOnly;
