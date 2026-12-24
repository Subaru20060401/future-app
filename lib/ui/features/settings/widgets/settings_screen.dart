// 💡 設定の画面（Phase 5-6c で ViewModel へ移した。以前は lib/screens/settings_screen.dart で AppState を直接見ていた）。
//   状態は settingsProvider、操作は settingsActionsProvider（Gmail・ドライブ・通知・カレンダーの窓口を通す）。
//   Google アカウントの行（GoogleAccountTile）・競合を選ばせる同期（runDriveSyncFrom）・パスコード・Gemini のキーのシートは、
//     ほかの画面と共用なので lib/widgets にある
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/widgets/home_layout_screen.dart';
import '../../../../background_themes.dart';
import '../../../../build_info.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/drive_sync_dialog.dart';
import '../../../../widgets/gemini_settings_sheet.dart';
import '../../../../widgets/google_account_tile.dart';
import '../../../../widgets/passcode_settings.dart';
import '../../backup/widgets/backup_sheets.dart';
import '../../budget/widgets/budget_screen.dart';
import '../../cards/widgets/card_days_sheet.dart';
import '../../cards/widgets/card_settings_screen.dart';
import '../../gmail/widgets/gmail_screen.dart';
import '../../sync/widgets/event_log_screen.dart';
import '../../sync/widgets/sync_widgets.dart';
import '../../workplaces/widgets/workplace_list_screen.dart';
import '../../../core/routes.dart';
import '../view_models/settings_view_model.dart';
import '../../../notice.dart';
import '../../../tokens.dart';
import '../../../form_parts.dart';
import '../../../components.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final gemini = ref.watch(geminiSummaryProvider);

    final actions = ref.read(settingsActionsProvider);
    void open(Widget screen, {bool viewOnly = true}) => Navigator.push(
        context, viewOnly ? viewRoute((_) => screen) : MaterialPageRoute<void>(builder: (_) => screen));

    return Scaffold(
      appBar: AppBar(title: const Text('設定')),
      body: PageList(
        children: [
          CardGroup(
            title: '連携と同期',
            caption: 'メールの取り込み・ドライブ・カレンダーは、同じGoogleアカウントを使います',
            children: [
              const GoogleAccountTile(),
              // 💡 端末をまたいでデータを持ち回るための同期。
              //   保存先はDriveのアプリ専用フォルダ（他のファイルには触れない）。
              SwitchListTile(
                secondary: const Icon(Icons.cloud_sync_outlined),
                title: const Text('Googleドライブと同期'),
                subtitle: Text(s.driveSyncLabel),
                value: s.driveSyncEnabled,
                onChanged: (v) => v ? turnOnDriveSync(context) : _setDriveSync(context, false),
              ),
              if (usesSync(ref)) const SyncStatusTile(),
              _Row(
                icon: Icons.mail_outline,
                title: 'メールの取得結果を見る',
                subtitle: '取り込んだ明細の確認・手動取得',
                onTap: () => open(const GmailScreen()),
              ),
            ],
          ),
          CardGroup(
            title: 'お金の設定',
            children: [
              _Row(
                icon: Icons.storefront_outlined,
                title: '勤務先の管理',
                subtitle: 'バイト先・時給・交通費・各種手当の登録',
                onTap: () => open(const WorkplaceListScreen()),
              ),
              _Row(
                icon: Icons.credit_card,
                title: 'カードの締め日・引き落とし日',
                subtitle: 'カレンダー表示と、引き落としのお知らせに使います',
                onTap: () => showCardDaysSheet(context),
              ),
              _Row(
                icon: Icons.percent,
                title: 'カードの金利設定',
                subtitle: '分割払いに使う年率を設定',
                onTap: () => open(const CardSettingsScreen(), viewOnly: false),
              ),
              _Row(
                icon: Icons.savings_outlined,
                title: '予算の設定',
                subtitle: 'カテゴリ別の月予算と超過チェック',
                onTap: () => open(const BudgetScreen(), viewOnly: false),
              ),
              _Row(
                icon: Icons.document_scanner_outlined,
                title: 'シフト画像の読み取り（Gemini）',
                subtitle: gemini.value ?? 'APIキーとモデルの設定',
                onTap: () async {
                  await showGeminiSettingsSheet(context);
                  // 💡 閉じたらキー・モデルの説明を読み直す
                  if (context.mounted) ref.invalidate(geminiSummaryProvider);
                },
              ),
            ],
          ),
          CardGroup(
            title: '表示',
            caption: 'この端末だけの設定です',
            children: [
              _Row(
                icon: Icons.palette_outlined,
                title: 'アプリの背景色',
                subtitle: '現在: ${backgroundThemeByKey(s.backgroundTheme).label}',
                onTap: () => _showBackgroundPicker(context, ref, s.backgroundTheme),
              ),
              _Row(
                icon: Icons.dashboard_customize_outlined,
                title: 'ホームの並びと表示',
                subtitle: '出すカードと順番を変える',
                onTap: () => open(const HomeLayoutScreen(), viewOnly: false),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.calendar_month_outlined),
                title: const Text('翌々月の残高の見込みを出す'),
                subtitle: const Text('ホームに、翌々月末の見込みも出します'),
                value: s.showMonthAfterNext,
                onChanged: actions.setShowMonthAfterNext,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.wallet),
                title: const Text('財布の現金を使う'),
                subtitle: const Text('ホームに「財布の現金」を出します（口座の見込みには入れません）'),
                value: s.showWalletCash,
                onChanged: actions.setShowWalletCash,
              ),
            ],
          ),
          CardGroup(
            title: 'カレンダーと通知',
            children: [
              // 💡 Googleカレンダーへ書き出す。iPhone/Macの純正カレンダーには、
              //   端末側でGoogleアカウントを追加すれば自動的に届く。
              SwitchListTile(
                secondary: const Icon(Icons.event_available_outlined),
                title: const Text('Googleカレンダーに自動連携'),
                subtitle: Text(s.calendarAutoSync
                    ? 'シフト・予定・給料日・引き落とし日を書き出しています。iPhoneやMacの純正カレンダーには、端末の設定でGoogleアカウントを追加すると出ます'
                    : 'シフト・予定・給料日・引き落とし日を「ポケットメイド」カレンダーへ書き出し'),
                value: s.calendarAutoSync,
                onChanged: (v) async {
                  if (v && !await _ensureGoogle(context, actions)) return;
                  if (!context.mounted) return;
                  if (v) showNotice(context, 'カレンダーへ同期中...');
                  final r = await actions.setCalendarAutoSync(v);
                  if (r == null || !context.mounted) return;
                  showNotice(context, r.message);
                },
              ),
              // 💡 通知はカレンダーの通知として届く（アプリを閉じていても届く）
              if (s.calendarAutoSync) ...[
                _Row(
                  icon: Icons.notifications_active_outlined,
                  title: 'シフトの通知',
                  subtitle: shiftReminderLabel(s.shiftReminder),
                  onTap: () => _pickShiftReminder(context, ref, s.shiftReminder),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.warning_amber),
                  title: const Text('残高不足の通知'),
                  subtitle: const Text('引き落としで足りなくなる見込みの日の3日前と前日の9時に通知'),
                  value: s.shortfallAlerts,
                  onChanged: actions.setShortfallAlerts,
                ),
              ],
              // 💡 端末アプリ版だけ。Web版の通知はGoogleカレンダーの通知で届く（上の項目）。
              if (!kIsWeb) ...[
                _Row(
                  icon: Icons.notifications_none,
                  title: '通知を許可',
                  subtitle: '支払い・やることのお知らせを受け取る',
                  onTap: () async {
                    final message = await actions.requestNotificationPermission();
                    if (context.mounted) showNotice(context, message);
                  },
                ),
                _Row(
                  icon: Icons.warning_amber,
                  title: '残高不足チェック',
                  subtitle: '今月末がマイナスなら通知でお知らせ',
                  onTap: () async {
                    final message = await actions.checkShortage();
                    if (context.mounted) showNotice(context, message);
                  },
                ),
              ],
            ],
          ),
          CardGroup(
            title: 'セキュリティ',
            children: [
              const PasscodeSettings(),
              SwitchListTile(
                secondary: const Icon(Icons.login),
                title: const Text('起動時にログインを求める'),
                subtitle: const Text('ログインするとドライブから自分のデータが出てきます'),
                value: s.requireGoogleLogin,
                onChanged: (v) async {
                  if (v && !await _ensureGoogle(context, actions)) return;
                  final error = await actions.setRequireGoogleLogin(v);
                  if (error != null && context.mounted) showNotice(context, error);
                },
              ),
            ],
          ),
          CardGroup(
            title: 'データ',
            children: [
              _Row(
                icon: Icons.save_alt,
                title: 'データのバックアップ',
                subtitle: 'ファイルに書き出す・ファイルから戻す',
                onTap: () => showBackupSheet(context),
              ),
              if (!kIsWeb) ...[
                SwitchListTile(
                  secondary: const Icon(Icons.backup_outlined),
                  title: const Text('自動バックアップ'),
                  subtitle: Text(s.autoBackupLabel),
                  value: s.autoBackupEnabled,
                  onChanged: actions.setAutoBackupEnabled,
                ),
                _Row(
                  icon: Icons.restore,
                  title: 'バックアップから復元',
                  subtitle: '自動保存されたバックアップ一覧',
                  onTap: () => showRestoreBackupSheet(context),
                ),
              ],
            ],
          ),
          // 💡 普段は使わない項目（手動の更新・取り込み直し・置き換え・解析の確認）。長い一覧に混ぜると
          //   普段の設定が探しにくく、取り返しのつかない操作を押しやすいので、開いたときだけ出す。
          CardGroup(
            title: '困ったとき',
            children: [
              ExpansionTile(
                shape: const Border(),
                leading: const Icon(Icons.sync),
                title: const Text('手動の更新と診断'),
                subtitle: const Text('ふだんは自動で更新します'),
                children: [
                  _Row(
                    icon: Icons.mark_email_read_outlined,
                    title: 'カード利用メールを今すぐ取得',
                    subtitle: '先月と今月の分を確認します',
                    onTap: () => _fetchMails(context, ref, '取得中...'),
                  ),
                  if (s.driveSyncEnabled) ...[
                    _Row(
                      icon: Icons.sync,
                      title: '今すぐ同期',
                      subtitle: '両方変わっていたら、どちらを残すか選べます',
                      onTap: () async {
                        if (!await _ensureGoogle(context, actions)) return;
                        if (context.mounted) await runDriveSyncFrom(context);
                      },
                    ),
                    _Row(
                      icon: Icons.help_outline,
                      title: '同期の診断',
                      subtitle: 'データが出てこないときはここを見てください',
                      onTap: () => _showDebug(context, '同期の診断', actions.diagnoseDrive),
                    ),
                    _Row(
                      icon: Icons.cloud_download_outlined,
                      title: 'ドライブの内容で置き換える',
                      subtitle: 'この端末のデータは消えます',
                      danger: true,
                      onTap: () => _overwrite(context, 'ドライブの内容で置き換える',
                          'この端末のデータはすべて消えて、ドライブの内容になります。', actions, actions.replaceWithDrive),
                    ),
                    _Row(
                      icon: Icons.cloud_upload_outlined,
                      title: 'この端末の内容で上書きする',
                      subtitle: 'ドライブのデータは消えます',
                      danger: true,
                      onTap: () => _overwrite(context, 'この端末の内容で上書きする',
                          'ドライブにある内容はすべて消えて、この端末の内容になります。', actions, actions.overwriteDrive),
                    ),
                  ],
                ],
              ),
              ExpansionTile(
                shape: const Border(),
                leading: const Icon(Icons.build_outlined),
                title: const Text('メールの取り込み直し'),
                subtitle: const Text('取り込みの内容がおかしいときだけ使います'),
                children: [
                  _Row(
                    icon: Icons.cleaning_services_outlined,
                    title: 'メールの解析キャッシュを消す',
                    subtitle: '次回の更新が遅くなります',
                    onTap: () async {
                      await actions.clearMailCache();
                      if (context.mounted) showNotice(context, 'キャッシュを消しました');
                    },
                  ),
                  _Row(
                    icon: Icons.history,
                    title: '過去2年分をすべて取り込み直す',
                    subtitle: '時間がかかります（漏れた過去分もまとめて取得）',
                    onTap: () => _fetchMails(context, ref, '全期間を取得中... 少し時間がかかります', full: true),
                  ),
                  _Row(
                    icon: Icons.bug_report_outlined,
                    title: '楽天メールの中身を確認',
                    subtitle: '最新の楽天メール本文を表示',
                    onTap: () => _showDebug(context, '楽天メールの本文',
                        () => actions.mailRawBody('from:rakuten-card.co.jp カード利用のお知らせ')),
                  ),
                  _Row(
                    icon: Icons.bug_report_outlined,
                    title: 'Amazonの取得状況を確認',
                    subtitle: '発送・注文メール件数と抽出結果を表示',
                    onTap: () => _showDebug(context, 'Amazonの取得状況', actions.amazonMailSummary),
                  ),
                  _Row(
                    icon: Icons.bug_report_outlined,
                    title: 'アプリ内のAmazon登録状況',
                    subtitle: '取り込み後にアプリへ残っているAmazon明細',
                    onTap: () {
                      final report = actions.amazonInAppReport();
                      _showDebug(context, 'アプリ内のAmazon明細', () async => report);
                    },
                  ),
                  _Row(
                    icon: Icons.bug_report_outlined,
                    title: 'Amazon発送メールの中身を確認',
                    subtitle: '最新の発送メール本文を表示',
                    onTap: () => _showDebug(context, 'Amazon発送メールの本文',
                        () => actions.mailRawBody('from:shipment-tracking@amazon.co.jp')),
                  ),
                ],
              ),
              _Row(
                icon: Icons.receipt_long_outlined,
                title: '動作の記録',
                subtitle: '保存・メールの確認・同期が、いつうまくいったか',
                onTap: () => open(const EventLogScreen()),
              ),
            ],
          ),
          // 💡 「直したのに反映されない」がキャッシュのせいか判断できるように、
          //   今動いているビルドを表示する。
          const SizedBox(height: AppSpace.s),
          PageNote('バージョン  $buildLabel'),
        ],
      ),
    );
  }
}

/// 設定の 1 行。[danger] は取り返しのつかない操作（印の色と、押したあとの確認で示す）
class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, this.subtitle, required this.onTap, this.danger = false});

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(icon, color: danger ? AppColors.warning : null),
        title: Text(title, style: danger ? const TextStyle(color: AppColors.warning) : null),
        subtitle: subtitle == null ? null : Text(subtitle!),
        trailing: danger ? null : const Icon(Icons.chevron_right, color: AppColors.subtle),
        onTap: onTap,
      );
}

// 片方のデータをもう片方で置き換える（確認してから行い、結果を知らせる）
Future<void> _overwrite(BuildContext context, String title, String body, SettingsActions actions,
    Future<({bool ok, String message})> Function() run) async {
  if (!await _ensureGoogle(context, actions)) return;
  if (!context.mounted) return;
  if (!await confirmAction(context, title: title, message: body, action: '実行する', danger: true)) return;
  final r = await run();
  if (context.mounted) showNotice(context, r.message);
}

/// ドライブとの同期を始める（連携していなければ、この操作の中で連携まで済ませる）。設定とホームの案内から
Future<void> turnOnDriveSync(BuildContext context) async {
  final actions = ProviderScope.containerOf(context, listen: false).read(settingsActionsProvider);
  // 💡 未連携のままONにしても同期できない
  if (!await _ensureGoogle(context, actions) || !context.mounted) return;
  if (await _setDriveSync(context, true) && context.mounted) await runDriveSyncFrom(context);
}

// ⚠️ 保存できなかったら false（次に開いたときは前の設定に戻るため、同期を始めない）
Future<bool> _setDriveSync(BuildContext context, bool on) async {
  final error = await ProviderScope.containerOf(context, listen: false).read(settingsActionsProvider).setDriveSyncEnabled(on);
  if (error == null) return true;
  if (context.mounted) showNotice(context, error);
  return false;
}

// 連携済みなら true。未連携ならその場で連携を求める（ボタン操作から呼ぶこと）。
// 💡 ページを移動して連携する途中は知らせない（このあとページが切り替わる）
Future<bool> _ensureGoogle(BuildContext context, SettingsActions actions) async {
  final r = await actions.ensureGoogle();
  if (r == GoogleConnectResult.failed && context.mounted) {
    showNotice(context, 'Googleとの連携が必要です。ポップアップがブロックされていないか確認してください。');
  }
  return r == GoogleConnectResult.connected;
}

// カード利用のメールを取り込む（許可が無ければ、この操作の中で求めてからもう一度。ViewModel の窓口が行う）
Future<void> _fetchMails(BuildContext context, WidgetRef ref, String progress, {bool full = false}) async {
  final actions = ref.read(settingsActionsProvider);
  showNotice(context, progress);
  final message = await actions.fetchMails(full: full);
  if (context.mounted) showNotice(context, message);
}

// 診断・メールの本文をダイアログで出す（読み取りの調整用）
// ⚠️ 読み込み中と結果は 1 つのダイアログの中で切り替える。以前は読み終えてから「いちばん上の画面」を閉じていて、
//   待っている間に外側を押して閉じていると、アプリの画面そのものを閉じて真っ白になっていた
Future<void> _showDebug(BuildContext context, String title, Future<String> Function() load) => showDialog<void>(
      context: context,
      builder: (_) => _DebugDialog(title: title, load: load),
    );

class _DebugDialog extends StatefulWidget {
  const _DebugDialog({required this.title, required this.load});

  final String title;
  final Future<String> Function() load;

  @override
  State<_DebugDialog> createState() => _DebugDialogState();
}

class _DebugDialogState extends State<_DebugDialog> {
  late final Future<String> _text = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _text,
        builder: (context, snapshot) {
          final text = snapshot.hasError ? '取得できませんでした（${snapshot.error.runtimeType}）' : snapshot.data;
          return AlertDialog(
            title: Text(widget.title),
            content: SizedBox(
              width: double.maxFinite,
              child: text == null
                  ? const Center(
                      heightFactor: 1,
                      child: Padding(padding: EdgeInsets.all(AppSpace.xl), child: CircularProgressIndicator()))
                  : SingleChildScrollView(child: SelectableText(text)),
            ),
            actions: [
              if (text != null)
                TextButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    showNotice(context, 'コピーしました');
                  },
                  child: const Text('コピー'),
                ),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる')),
            ],
          );
        },
      );
}

// 背景色（グラデーション）を選ぶ
void _showBackgroundPicker(BuildContext context, WidgetRef ref, String current) {
  final actions = ref.read(settingsActionsProvider);
  showAppSheet<void>(
    context,
    (_) => SheetBody(
      title: 'アプリの背景色',
      children: [
        GridView.extent(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          maxCrossAxisExtent: 96,
          mainAxisSpacing: AppSpace.s,
          crossAxisSpacing: AppSpace.s,
          childAspectRatio: 0.85,
          children: [
            for (final t in kBackgroundThemes)
              Semantics(
                button: true,
                selected: t.key == current,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.s),
                  onTap: () {
                    actions.setBackgroundTheme(t.key);
                    Navigator.pop(context);
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: t.colors),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: t.key == current ? AppColors.brandDeep : AppColors.line,
                            width: t.key == current ? 3 : 1,
                          ),
                        ),
                        child: t.key == current
                            ? const CircleAvatar(
                                radius: 12,
                                backgroundColor: AppColors.surface,
                                child: Icon(Icons.check, size: 18, color: AppColors.brandDeep),
                              )
                            : null,
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Text(t.label, style: AppText.caption),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

Future<void> _pickShiftReminder(BuildContext context, WidgetRef ref, ShiftReminder current) async {
  final actions = ref.read(settingsActionsProvider);
  final picked = await showAppSheet<ShiftReminder>(
    context,
    (ctx) => SheetBody(
      title: 'シフトの通知',
      caption: 'Googleカレンダーの通知として届きます（アプリを閉じていても届きます）。まだ始まっていないシフトにも反映します',
      children: [
        for (final m in ShiftReminder.values)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(shiftReminderLabel(m)),
            selected: m == current,
            trailing: m == current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(ctx, m),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  await actions.setShiftReminder(picked);
}
