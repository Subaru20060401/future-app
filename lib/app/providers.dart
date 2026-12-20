// 💡 Riverpod の結線（設計 §2・§3・§4.3・§4.4。Phase 5）。Service・Store・Repository・計算・時計の Provider をここに置く。
//   ・コード生成は使わない（Q1）。Provider は手で書く
//   ・移行中（Phase 5 の途中）は今の AppState を根で渡し（appStateProvider の overrideWithValue）、同じ Store・Repository を使う。
//     Phase 5 の最後に、ここで Store・Repository を作る形に変えて AppState を外す
//   ⚠️ lib/domain・lib/data は Riverpod を import しない（architecture_test で検査）。Provider はここと画面（ViewModel）だけ
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_state.dart';
import 'calendar_export.dart';
import 'calendar_linked_actions.dart';
import 'gmail_link.dart';
import 'household_session.dart';
import 'shift_image_reader.dart';
import '../data/stores/household_store.dart';
import '../domain/household/household_calc.dart';
import '../domain/repositories/balance_repository.dart';
import '../domain/repositories/budget_repository.dart';
import '../domain/repositories/calendar_item_repository.dart';
import '../domain/repositories/card_repository.dart';
import '../domain/repositories/commitment_repository.dart';
import '../domain/repositories/shift_repository.dart';

/// 💡 失敗した Provider を Riverpod が自動で再試行しない（設計 §15 A6）。
///   再試行は同期の仕組み（Phase 6）のバックオフ 1 つに寄せ、二重に再試行しない。ProviderScope・ProviderContainer の retry に渡す
Duration? noAutomaticRetry(int retryCount, Object error) => null;

// ───── 移行中の橋渡し（Phase 5 の最後に消す） ─────

/// 今の AppState（main.dart・テストの入口で overrideWithValue する）。
/// ⚠️ ViewModel は AppState のメソッドを呼ばず、下の Repository・計算の Provider を使う。
///   カレンダーの書き出しのような外部への副作用が要る操作だけ、副作用の置き場所ができるまで AppState を通す
final appStateProvider = Provider<AppState>(
  (ref) => throw UnimplementedError('appStateProvider は根の ProviderScope で渡す（main.dart・テストの hostApp）'),
);

/// 家計の部品をまとめる側（lib/app/household_session.dart。Phase 5-7b）。Store・Repository・カレンダーへの書き出し・
/// 端末の設定・ドライブ同期の記録・読込・取り込みはここから取る。
/// ⚠️ 移行中は AppState が作ったもの（AppState と同じ部品を共有する）。5-8 で根の ProviderScope で渡す形にする
final householdSessionProvider = Provider<HouseholdSession>((ref) => ref.watch(appStateProvider).session);

// ───── 時計 ─────

/// 時計（「今」を返す関数）。家計の部品と同じ時計（テストで固定した時計もそのまま使う）
final clockProvider = Provider<DateTime Function()>((ref) => ref.watch(householdSessionProvider).clock);

/// 今の時刻（分単位で進む）。計算の「今」に使う。
/// 💡 以前の AppState は呼ぶたびに時計を読んでいた。計算を使い回すので、分が変わったときだけ読み直す
///   （「終わったシフトを出さない」など時刻で変わる表示が、最大 1 分遅れる）。
///   ⚠️ 時計が同じ値を返し続けるとき（テストで固定）は、値が変わらないので作り直さない
final nowProvider = NotifierProvider<NowNotifier, DateTime>(NowNotifier.new);

class NowNotifier extends Notifier<DateTime> {
  Timer? _timer;

  @override
  DateTime build() {
    final clock = ref.watch(clockProvider);
    ref.onDispose(() => _timer?.cancel());
    final now = clock();
    _scheduleNextMinute(clock, now);
    return now;
  }

  // 次の分の始まりで読み直す（Timer.periodic だと端末が眠った後にずれたままになるので、毎回合わせ直す）
  void _scheduleNextMinute(DateTime Function() clock, DateTime now) {
    _timer?.cancel();
    final next = DateTime(now.year, now.month, now.day, now.hour, now.minute + 1);
    var wait = next.difference(now);
    if (wait <= Duration.zero) wait = const Duration(minutes: 1);
    _timer = Timer(wait, () {
      final t = clock();
      state = t;
      _scheduleNextMinute(clock, t);
    });
  }

  /// 時計を今すぐ読み直す（画面に戻ってきたとき。眠っている間はタイマーが止まるため）
  void refresh() => state = ref.read(clockProvider)();
}

/// 今日（日付だけ）。日付が変わったときだけ変わる（同じ日のうちは、これを見ている Provider を作り直さない）
final todayProvider = Provider<DateTime>((ref) {
  final now = ref.watch(nowProvider);
  return DateTime(now.year, now.month, now.day);
});

// ───── 家計データ ─────

/// 家計データの正本・保存の列・取り込みの鍵（lib/data/stores/household_store.dart）
final householdStoreProvider = Provider<HouseholdStore>((ref) => ref.watch(householdSessionProvider).store);

/// 家計データのリビジョン（取引・取り込み・読込で上がる）。家計データから作る値はこれを見て作り直す。
/// 💡 保存の状態・取り込みの鍵だけが変わった通知では変わらない（予想を計算し直さない）
final householdRevisionProvider = NotifierProvider<HouseholdRevisionNotifier, int>(HouseholdRevisionNotifier.new);

class HouseholdRevisionNotifier extends Notifier<int> {
  @override
  int build() {
    final store = ref.watch(householdStoreProvider);
    void onRevision() => state = store.revision;
    store.addRevisionListener(onRevision);
    ref.onDispose(() => store.removeRevisionListener(onRevision));
    return store.revision;
  }
}

/// 家計データの計算の入口（予想・確認待ち・支出・収入・請求の規則）。
/// 💡 リビジョンか「今」（分）が変わったときだけ作り直し、全画面で共有する（以前はホームを 1 回描くたびに予想を 6 回計算していた）。
/// ⚠️ 受け取った HouseholdCalc を取引の外で持ち続けない（中のリストは正本と同じもの。後の変更が混ざる）。
///   ViewModel は build の中で必要な値を取り出して、不変の状態にする
final householdCalcProvider = Provider<HouseholdCalc>((ref) {
  ref.watch(householdRevisionProvider);
  final now = ref.watch(nowProvider);
  return HouseholdCalc(ref.watch(householdStoreProvider).state.view(), now);
});

// ───── Repository（家計データを変える窓口。取引は Repository の中） ─────

final shiftRepositoryProvider = Provider<ShiftRepository>((ref) => ref.watch(householdSessionProvider).shiftRepository);
final calendarItemRepositoryProvider =
    Provider<CalendarItemRepository>((ref) => ref.watch(householdSessionProvider).calendarItemRepository);
final cardRepositoryProvider = Provider<CardRepository>((ref) => ref.watch(householdSessionProvider).cardRepository);
final commitmentRepositoryProvider =
    Provider<CommitmentRepository>((ref) => ref.watch(householdSessionProvider).commitmentRepository);
final balanceRepositoryProvider =
    Provider<BalanceRepository>((ref) => ref.watch(householdSessionProvider).balanceRepository);
final budgetRepositoryProvider = Provider<BudgetRepository>((ref) => ref.watch(householdSessionProvider).budgetRepository);

// ───── 外部への副作用を伴う操作 ─────

/// カレンダーへの書き出しの段取り（lib/app/calendar_export.dart。5-4a で AppState から移した）。
/// 💡 家計の部品をまとめる側が作ったもの（AppState の同じ名前のメソッドもここを呼ぶ＝同じ「走っている」の記録を共有する）
final calendarExportProvider = Provider<CalendarExport>((ref) => ref.watch(householdSessionProvider).calendarExport);

/// カレンダーへの書き出しを伴う操作（lib/app/calendar_linked_actions.dart）。実装は CalendarExport
final calendarLinkedActionsProvider = Provider<CalendarLinkedActions>((ref) => ref.watch(calendarExportProvider));

/// 💡 Gmail 連携の画面の操作（ログイン・解除・過去 2 年分の取得）。lib/app/gmail_link.dart。テストでは偽物に差し替える
final gmailLinkProvider = Provider<GmailLink>((ref) => SessionGmailLink(ref.watch(householdSessionProvider)));

/// 💡 シフト表の画像の読み取り（端末の中・Gemini）と、読み取る人の名前（lib/app/shift_image_reader.dart）。
///   テストでは偽物に差し替える
final shiftImageReaderProvider = Provider<ShiftImageReader>((ref) => const DefaultShiftImageReader());
