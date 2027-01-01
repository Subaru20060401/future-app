// 💡 アプリ全体の見た目（Phase 8）。ボタン・入力欄・ダイアログなどの形はここで 1 回だけ決め、画面では指定しない。
//   以前は main.dart に書いていて、画面ごとに緑の保存ボタン・赤い確認ボタンなど、ばらばらの色が付いていた。
import 'package:flutter/material.dart';

import '../background_themes.dart';
import 'tokens.dart';

const String _font = 'NotoSansJP'; // 同梱の日本語フォント（Web でも確実に日本語が出るように）

/// カードの外（グラデーションの背景の上）に直接置く文字の色。
/// 💡 背景の「ナイト」は暗いので、明るい背景用の色のままだと読めない
@immutable
class BackdropColors extends ThemeExtension<BackdropColors> {
  const BackdropColors({required this.title, required this.text, required this.subtle});

  static const light = BackdropColors(title: AppColors.brandDeep, text: AppColors.text, subtle: AppColors.subtle);
  static const dark = BackdropColors(title: Color(0xFFFFD9E6), text: Color(0xFFF6EFF8), subtle: Color(0xFFD9CFE6));

  final Color title, text, subtle;

  static BackdropColors of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<OnSurface>() != null
      ? light
      : Theme.of(context).extension<BackdropColors>() ?? light;

  @override
  BackdropColors copyWith({Color? title, Color? text, Color? subtle}) =>
      BackdropColors(title: title ?? this.title, text: text ?? this.text, subtle: subtle ?? this.subtle);

  @override
  BackdropColors lerp(BackdropColors? other, double t) => other == null
      ? this
      : BackdropColors(
          title: Color.lerp(title, other.title, t)!,
          text: Color.lerp(text, other.text, t)!,
          subtle: Color.lerp(subtle, other.subtle, t)!,
        );
}

/// 白い面（シート・カード）の中。背景が暗いテーマでも、ここの文字は濃い色のままにする
class OnSurface extends InheritedWidget {
  const OnSurface({super.key, required super.child});

  @override
  bool updateShouldNotify(OnSurface oldWidget) => false;
}

final ColorScheme _scheme = ColorScheme.fromSeed(seedColor: Colors.pink).copyWith(
  primary: AppColors.brand,
  onPrimary: Colors.white,
  primaryContainer: AppColors.brandSoft,
  onPrimaryContainer: AppColors.brandDeeper,
  secondary: AppColors.brandDeep,
  onSecondary: Colors.white,
  secondaryContainer: AppColors.brandSoft,
  onSecondaryContainer: AppColors.brandDeeper,
  error: AppColors.warning,
  surface: Colors.white,
  onSurface: AppColors.text,
  onSurfaceVariant: AppColors.subtle,
  outline: AppColors.outline,
  outlineVariant: AppColors.line,
  surfaceTint: Colors.transparent,
);

final RoundedRectangleBorder _buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.m));
const Size _minButton = Size(AppSpace.minTap, AppSpace.minTap);
const TextStyle _buttonText = TextStyle(fontSize: 14, fontWeight: FontWeight.bold, fontFamily: _font);
const EdgeInsets _buttonPadding = EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: AppSpace.s);

OutlineInputBorder _field(Color c, [double width = 1]) =>
    OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.m), borderSide: BorderSide(color: c, width: width));

/// [darkBackdrop]: 背景（グラデーション）が暗いか。カードの中は、どちらでも白いまま
ThemeData buildAppTheme({bool darkBackdrop = false}) {
  final backdrop = darkBackdrop ? BackdropColors.dark : BackdropColors.light;
  final filled = FilledButton.styleFrom(
      minimumSize: _minButton, padding: _buttonPadding, shape: _buttonShape, textStyle: _buttonText);
  return ThemeData(
    colorScheme: _scheme,
    fontFamily: _font,
    extensions: [backdrop],
    // 💡 背景は AppBackdrop のグラデーションを見せるため透明に
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: backdrop.title,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, fontFamily: _font, color: backdrop.title),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      margin: const EdgeInsets.symmetric(horizontal: AppSpace.m, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.brandDeep,
      titleTextStyle: TextStyle(fontSize: 14, fontFamily: _font, color: AppColors.text),
      subtitleTextStyle: TextStyle(fontSize: 12, fontFamily: _font, color: AppColors.subtle),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.line, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(style: filled),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        backgroundColor: AppColors.brand,
        foregroundColor: Colors.white,
        minimumSize: _minButton,
        padding: _buttonPadding,
        shape: _buttonShape,
        textStyle: _buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.brandDeep,
        side: const BorderSide(color: AppColors.outline),
        minimumSize: _minButton,
        padding: _buttonPadding,
        shape: _buttonShape,
        textStyle: _buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.brandDeep,
        minimumSize: _minButton,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.m),
        shape: _buttonShape,
        textStyle: _buttonText,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: AppColors.brand,
      foregroundColor: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.surface,
      selectedColor: AppColors.brandSelected,
      side: const BorderSide(color: AppColors.outline),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.m)),
      iconTheme: const IconThemeData(color: AppColors.brandDeep, size: 18),
      deleteIconColor: AppColors.subtle,
      checkmarkColor: AppColors.brandDeeper,
      // ⚠️ 色と書体も指定する。書かないと Chip は既定の色を使わず、白い文字になって読めない（どの給料か選ぶ札など）
      labelStyle: const TextStyle(fontSize: 13, fontFamily: _font, color: AppColors.text),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: AppColors.brandSelected,
        selectedForegroundColor: AppColors.brandDeeper,
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.outline),
        shape: _buttonShape,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceMuted,
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.l, vertical: 14),
      border: _field(AppColors.outline),
      enabledBorder: _field(AppColors.outline),
      disabledBorder: _field(AppColors.line),
      focusedBorder: _field(AppColors.brand, 2),
      errorBorder: _field(AppColors.warning),
      focusedErrorBorder: _field(AppColors.warning, 2),
      labelStyle: const TextStyle(color: AppColors.subtle),
      hintStyle: const TextStyle(color: AppColors.subtle),
      helperStyle: AppText.caption,
      helperMaxLines: 3,
      errorMaxLines: 3,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sheet)),
      titleTextStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFamily: _font, color: AppColors.text),
      contentTextStyle: const TextStyle(fontSize: 14, height: 1.6, fontFamily: _font, color: AppColors.text),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: AppColors.outline,
      constraints: BoxConstraints(maxWidth: AppWidth.form),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet))),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.m)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: backdrop.title,
      unselectedLabelColor: backdrop.subtle,
      labelStyle: _buttonText,
      unselectedLabelStyle: const TextStyle(fontSize: 14, fontFamily: _font),
      indicatorColor: backdrop.title,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white.withValues(alpha: 0.96),
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.brandSoft,
      height: 68,
      // 💡 選んでも文字の大きさを変えない（幅 320 で「カレンダー」が切れないように）
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 12,
            fontFamily: _font,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.bold : FontWeight.normal,
            color: s.contains(WidgetState.selected) ? AppColors.brandDeep : AppColors.subtle,
          )),
      iconTheme: WidgetStateProperty.resolveWith((s) =>
          IconThemeData(size: 24, color: s.contains(WidgetState.selected) ? AppColors.brandDeep : AppColors.subtle)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.white.withValues(alpha: 0.6),
      indicatorColor: AppColors.brandSoft,
      selectedIconTheme: const IconThemeData(color: AppColors.brandDeep),
      unselectedIconTheme: const IconThemeData(color: AppColors.subtle),
      selectedLabelTextStyle:
          const TextStyle(fontSize: 12, fontFamily: _font, fontWeight: FontWeight.bold, color: AppColors.brandDeep),
      unselectedLabelTextStyle: const TextStyle(fontSize: 12, fontFamily: _font, color: AppColors.subtle),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.info,
      contentTextStyle: const TextStyle(fontSize: 14, fontFamily: _font, color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.m)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: AppColors.brand, linearTrackColor: AppColors.brandSoft),
    checkboxTheme: CheckboxThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5))),
  );
}

/// 全画面の後ろのグラデーションと、それに合わせたテーマ。💡 設定の背景の色を変えたときだけ作り直す
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.background, required this.child});

  final BackgroundTheme background;
  final Widget child;

  static final ThemeData _light = buildAppTheme(), _dark = buildAppTheme(darkBackdrop: true);

  @override
  Widget build(BuildContext context) => Theme(
        data: background.dark ? _dark : _light,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: background.colors,
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
          child: child,
        ),
      );
}
