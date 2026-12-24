// 💡 見た目の共通の決まり（色・文字・余白・角丸）。画面ごとに Colors.red や fontSize: 11 を直接書かず、ここを使う。
//   部品の形（ボタン・入力欄・ダイアログなど）は lib/ui/theme.dart、よく使う組み合わせは lib/ui/components.dart
//   ・ポケットメイドのピンクとやわらかい背景は残す
//   ・意味の色は「名前」で持つ。⚠️ 色だけで区別しない（金額は +/− と言葉、状態は「確定」「見込み」の文字を必ず添える）
//   ・文字は本文 14・補足 12 を下限にする（以前は 10〜11 の箇所があった）
//   ・押せる部分は 48×48 以上
//   ・文字と背景のコントラストは 4.5 以上（test/ui/theme_test.dart で確かめている）
import 'package:flutter/material.dart';

class AppColors {
  AppColors._();
  static const Color brand = Color(0xFFC2185B); // 主ボタン・選んでいるもの（白い文字で 5.8）
  static const Color brandDeep = Color(0xFFAD1457); // 見出しの印・押せる文字
  static const Color brandDeeper = Color(0xFF880E4F); // brandSoft の上の文字
  static const Color brandSoft = Color(0xFFFCE4EC); // 印の下地・控えめなボタン
  static const Color brandSelected = Color(0xFFF8BBD0); // 選んでいるチップ・タブ
  static const Color line = Color(0xFFF0DCE3); // カードの中の区切り
  static const Color outline = Color(0xFFD3A9B8); // 枠線のボタン・入力欄

  static const Color text = Color(0xFF2B2226);
  static const Color subtle = Color(0xFF5F6368); // 補足の文字（カード・明るい背景のどちらでも 4.5 以上）
  static const Color surface = Color(0xEBFFFFFF); // カードの白（少し透ける）
  static const Color surfaceMuted = Color(0xFFFFF5F8); // カードの中の、もう一段の枠

  static const Color income = Color(0xFF28742C); // 入金（緑。背景がナイトのときの、少し透けたカードの上でも 4.5 以上）
  static const Color incomeBg = Color(0xFFE8F5E9);
  static const Color expense = Color(0xFFC62828); // 出金（赤 800）
  static const Color expenseBg = Color(0xFFFFEBEE);
  static const Color warning = Color(0xFFB71C1C); // 足りない・失敗・消す
  static const Color warningBg = Color(0xFFFFEBEE);
  static const Color caution = Color(0xFF8D4E00); // 注意（橙系）
  static const Color cautionBg = Color(0xFFFFF3E0);
  static const Color info = Color(0xFF37474F);
  static const Color infoBg = Color(0xFFECEFF1);
  static const Color confirmed = Color(0xFF1565C0); // 確定（青 800）
  static const Color confirmedBg = Color(0xFFE3F2FD);
  static const Color estimated = Color(0xFF616161); // 見込み（灰 700）
}

class AppSpace {
  AppSpace._();
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double minTap = 48;
}

class AppRadius {
  AppRadius._();
  static const double s = 8; // 札・印の下地
  static const double m = 14; // ボタン・入力欄・バナー
  static const double card = 20;
  static const double sheet = 28; // シート・ダイアログ
}

/// 中身の最大幅（PC で横に伸びすぎて、名前と金額が離れないように）
class AppWidth {
  AppWidth._();
  static const double form = 640; // 1 列の画面・入力
  static const double page = 960; // 2 列にできる画面
}

class AppText {
  AppText._();
  static const TextStyle sheetTitle = TextStyle(fontSize: 18, fontWeight: FontWeight.bold);
  static const TextStyle title = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);
  static const TextStyle body = TextStyle(fontSize: 14);
  static const TextStyle bodyBold = TextStyle(fontSize: 14, fontWeight: FontWeight.bold);
  static const TextStyle caption = TextStyle(fontSize: 12, color: AppColors.subtle);
  static const TextStyle amountHero = TextStyle(fontSize: 36, fontWeight: FontWeight.bold, height: 1.2);
  static const TextStyle amountLarge = TextStyle(fontSize: 22, fontWeight: FontWeight.bold);
  static const TextStyle amount = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);
}

/// PC など広い画面で 2 列にする幅
const double kWideLayoutWidth = 840;
