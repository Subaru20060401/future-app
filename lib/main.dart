import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/device_settings.dart';
import 'app/household_session.dart';
import 'app/providers.dart';
import 'app/sync/sync_providers.dart';
import 'background_themes.dart';
import 'gmail_service.dart';
import 'data/services/google/google_redirect_auth.dart';
import 'lock_service.dart';
import 'notification_service.dart';
import 'google_calendar_sync.dart';
import 'ui/features/calendar/widgets/calendar_screen.dart';
import 'ui/features/home/widgets/home_screen.dart';
import 'ui/features/todo/widgets/todo_screen.dart';
import 'ui/features/payments/widgets/payment_screen.dart';
import 'ui/features/settings/widgets/settings_screen.dart';
import 'widgets/app_gate.dart';
import 'gemini_client.dart';
import 'widgets/data_lock_overlay.dart';
import 'widgets/editing_route_observer.dart';
import 'widgets/lock_gate.dart';
import 'widgets/sync_host.dart';
import 'widgets/undo_bar.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ja_JP', null);
  // 💡 保存してあるGeminiのキー・モデルを先に読む（設定画面の表示に使う）
  await GeminiClient.instance.load();
  // 💡 通知とカレンダー連携は端末アプリ専用。Webでは使えないので繋がない。
  if (!kIsWeb) {
    await NotificationService.instance.init();
  }

  // 💡 Googleの許可画面から戻ってきた直後なら、URLのトークンを受け取って保存する。
  //   （iOSはポップアップが使えないため、ページ移動で許可をもらう経路がある）
  final redirected = consumeRedirectResult();
  if (redirected != null) {
    await GmailService.instance
        .saveRedirectToken(redirected.token, redirected.expiry);
  } else {
    // 💡 アクセストークンは1時間で切れるうえ、ブラウザではリフレッシュできない。
    //   そのままだと開くたびに「連携し直す」を押すことになるので、
    //   切れていたら黙って取り直す（許可済みなら画面は出ずにすぐ戻る）。
    //   ⚠️ ページが移動するので、ここから下の組み立ては途中で捨てられる。
    //     取り込みも同期も「最後まで終わってから反映」なので、途中で切れても壊れない。
    await GmailService.instance.loadAuthState();
    final authError = consumeRedirectError();
    if (authError != null) {
      // prompt=none で断られた＝本人の操作が要る。画面で理由を出す。
      GmailService.instance.noteRedirectError(authError);
    } else {
      await GmailService.instance.tryRestoreSilently();
    }
  }

  // 💡 パスコードの設定を先に読む（ロック中は中身を一切描画しないため）
  await LockService.instance.load();

  // 💡 家計の部品（Store・Repository など）はここで 1 つだけ作り、根の ProviderScope で渡す。
  //   ⚠️ 読込は待たない（読み終えるまでホームは待つ。起動時の同期も ready を待つ）
  final session = HouseholdSession();
  //   ⚠️ 読めなかったら、理由はセッションが持ち、読込の失敗の画面が出る（lib/widgets/app_gate.dart）。ここでは握りつぶすだけ
  unawaited(session.load().catchError((Object _) {}));
  // 💡 カレンダー連携はGoogleカレンダー経由にする。
  //   iPhone/Macの純正カレンダーには、端末側でGoogleアカウントを追加すれば届く。
  //   端末アプリ専用だった device_calendar と違い、Web版でも動く。
  //   ⚠️ 両方つなぐと同じ予定が二重に出るので、Apple側は繋がない。
  session.calendarExport.hook = GoogleCalendarSync(session.calendarExport);
  // 💡 保存の容量が足りないとき、作り直せる Gmail の解析キャッシュを消して空きを作る（補助策）
  session.store.freeStorageSpace = GmailService.instance.clearCache;
  if (!kIsWeb) {
    // 💡 データが変わるたびに通知を組み立て直す
    session.addListener(() {
      if (!session.isLoaded) return; // 読み終えていない・読めなかった（空の中身で、組んである通知を消さない）
      NotificationService.instance.rescheduleAll(session.store.state);
    });
  }

  runApp(
    // 💡 Riverpod（Phase 5）の根。⚠️ 自動の再試行はしない（noAutomaticRetry。設計 §15 A6）
    ProviderScope(
      retry: noAutomaticRetry,
      overrides: [householdSessionProvider.overrideWithValue(session)],
      child: const MyApp(),
    ),
  );
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  // 💡 ダイアログ・入力の画面が開いている間は、ドライブの自動の取り込みを待たせる（画面の下で中身が入れ替わらないように）
  late final _editing = EditingRouteObserver(ref.read(editingSessionProvider));

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.pink);
    return MaterialApp(
      title: 'ポケットメイド',
      debugShowCheckedModeBanner: false,
      navigatorObservers: [_editing],
      // 💡 DatePicker/TimePicker などMaterialウィジェットを日本語表示にする
      locale: const Locale('ja'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ja'), Locale('en')],
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        // 💡 同梱の日本語フォント（Webでも確実に日本語が出るように）
        fontFamily: 'NotoSansJP',
        // 💡 背景は builder のグラデーションを見せるため透明に
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: const AppBarTheme(
          // グラデーション背景に馴染ませるため透明＋影なし
          backgroundColor: Colors.transparent,
          foregroundColor: Color(0xFFAD1457),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white.withValues(alpha: 0.85),
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.pink.withValues(alpha: 0.15),
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        listTileTheme: const ListTileThemeData(iconColor: Colors.pink),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: Colors.pink,
          foregroundColor: Colors.white,
        ),
        chipTheme: ChipThemeData(
          selectedColor: Colors.pink[100],
          backgroundColor: Colors.pink[50],
          // ⚠️ 色と書体も指定する。書かないと Chip は既定の色を使わず、白い文字になって読めない（どの給料か選ぶ札など）
          labelStyle: TextStyle(fontSize: 13, fontFamily: 'NotoSansJP', color: scheme.onSurface),
        ),
        snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      ),
      // 💡 全ページ共通のグラデーション背景（設定で色を変更可能）
      //
      // ⚠️ ここで家計データを見張ると、データが変わるたびに
      //   アプリ全体（Navigator配下）が作り直される。
      //   同期は何度も notifyListeners を呼ぶので、表示中のSnackBarの
      //   アニメーションが取り残され、下のタブバーが浮いて余白が出ていた。
      //   背景色は backgroundTheme だけに依存するので、そこだけ監視し、
      //   画面本体は child としてそのまま通す（作り直さない）。
      builder: (context, child) => Consumer(
        child: child,
        builder: (context, ref, inner) {
          final bg = backgroundThemeByKey(ref.watch(deviceSettingsProvider.select((s) => s.backgroundTheme)));
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: bg.colors,
                stops: const [0.0, 0.5, 1.0],
              ),
            ),
            // 💡 取り込み中は全体を覆って操作を止める（成功・失敗のどちらでも、終われば消える）
            // 💡 画面ロックはその上。開いている画面・ダイアログごと隠す
            child: LockGate(child: DataLockOverlay(child: UndoBar(child: inner!))),
          );
        },
      ),
      home: const AppGate(child: MainNavigationScreen()),
    );
  }
}

/// ふだんの画面（下のタブ）。自動の同期は、この画面が出ている間だけ動く（SyncHost）
class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _selectedIndex = 0;

  // 💡 最初に開くのはホーム（残高と確認待ち）。既存の残高画面をホームに発展させた。
  final List<Widget> _screens = [
    const HomeScreen(),
    const CalendarScreen(),
    const TodoScreen(),
    const PaymentScreen(),
    const SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return SyncHost(
      child: Scaffold(
        // 💡 選択中の画面だけを表示（全画面同時保持をやめ、FAB/AppBarの混線を防止）
        // 💡 PCの広い画面では中身の幅を抑える（カードや金額が横に伸びすぎて、
        //   ラベルと金額が離れていた）。スマホ幅では何も変わらない。
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: _screens[_selectedIndex],
          ),
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (index) => setState(() => _selectedIndex = index),
          type: BottomNavigationBarType.fixed,
          selectedItemColor: Colors.pink,
          // 💡 選ぶと文字が大きくなる既定(14)だと、幅320pxで「カレンダー」が「カレン…」に切れた。
          //   選択中も同じ大きさにして、5つとも読めるようにする。
          selectedFontSize: 12,
          unselectedFontSize: 12,
          items: const [
            BottomNavigationBarItem(icon: Icon(Icons.home), label: 'ホーム'),
            BottomNavigationBarItem(icon: Icon(Icons.calendar_month), label: 'カレンダー'),
            BottomNavigationBarItem(icon: Icon(Icons.check_circle_outline), label: 'やること'),
            BottomNavigationBarItem(icon: Icon(Icons.payments), label: '支払い'),
            BottomNavigationBarItem(icon: Icon(Icons.settings), label: '設定'),
          ],
        ),
      ),
    );
  }
}
