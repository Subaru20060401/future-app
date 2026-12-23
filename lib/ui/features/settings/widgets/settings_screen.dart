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

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final gemini = ref.watch(geminiSummaryProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('設定'),
      ),
      body: ListView(
        children: [
          const _SectionHeader('Google連携と同期', note: 'メールの取り込みとドライブ同期は、同じGoogleアカウントを使います。'),
          // 連携はここ1か所（Gmail取込とドライブ同期で共用）
          const GoogleAccountTile(),
          const SyncStatusTile(),
          SwitchListTile(
            secondary: const Icon(Icons.login, color: Colors.lightBlue),
            title: const Text('起動時にログインを求める'),
            subtitle: const Text(
                'ログインするとドライブから自分のデータが出てきます',
                style: TextStyle(fontSize: 12)),
            value: s.requireGoogleLogin,
            onChanged: (v) async {
              final actions = ref.read(settingsActionsProvider);
              if (v && !await _ensureGoogle(context, actions)) return;
              final error = await actions.setRequireGoogleLogin(v);
              if (error != null && context.mounted) _toast(context, error);
            },
          ),
          // 💡 端末をまたいでデータを持ち回るための同期。
          //   保存先はDriveのアプリ専用フォルダ（他のファイルには触れない）。
          SwitchListTile(
            secondary: const Icon(Icons.cloud_sync, color: Colors.lightBlue),
            title: const Text('Googleドライブと同期'),
            subtitle: Text(s.driveSyncLabel),
            value: s.driveSyncEnabled,
            onChanged: (v) => v ? turnOnDriveSync(context) : _setDriveSync(context, false),
          ),
          if (s.driveSyncEnabled) ...[
            ListTile(
              dense: true,
              leading: const Icon(Icons.sync, color: Colors.lightBlue),
              title: const Text('今すぐ同期'),
              subtitle: const Text('ふだんは自動で同期します（両方変わっていたら選べます）'),
              onTap: () async {
                if (!await _ensureGoogle(context, ref.read(settingsActionsProvider))) return;
                if (context.mounted) await runDriveSyncFrom(context);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.help_outline, color: Colors.lightBlue),
              title: const Text('同期の診断'),
              subtitle: const Text('データが出てこないときはここを見てください'),
              onTap: () => _showDebug(context, '同期の診断', ref.read(settingsActionsProvider).diagnoseDrive),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.cloud_download, color: Colors.blueGrey),
              title: const Text('ドライブの内容で置き換える'),
              subtitle: const Text('この端末のデータは消えます'),
              onTap: () async {
                final actions = ref.read(settingsActionsProvider);
                if (!await _ensureGoogle(context, actions)) return;
                if (!context.mounted) return;
                final ok = await _confirm(context, 'ドライブの内容で置き換える',
                    'この端末のデータはすべて消えて、ドライブの内容になります。');
                if (ok != true) return;
                final r = await actions.replaceWithDrive();
                if (context.mounted) _toast(context, r.message);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.cloud_upload, color: Colors.blueGrey),
              title: const Text('この端末の内容で上書きする'),
              subtitle: const Text('ドライブのデータは消えます'),
              onTap: () async {
                final actions = ref.read(settingsActionsProvider);
                if (!await _ensureGoogle(context, actions)) return;
                if (!context.mounted) return;
                final ok = await _confirm(context, 'この端末の内容で上書きする',
                    'ドライブにある内容はすべて消えて、この端末の内容になります。');
                if (ok != true) return;
                final r = await actions.overwriteDrive();
                if (context.mounted) _toast(context, r.message);
              },
            ),
          ],
          ListTile(
            leading: const Icon(Icons.sync, color: Colors.red),
            title: const Text('カード利用メールを今すぐ取得'),
            subtitle: const Text('ふだんは自動で取り込みます。先月と今月の分を、今すぐ確認します'),
            onTap: () => _fetchMails(context, ref, '取得中...'),
          ),
          ListTile(
            leading: const Icon(Icons.mail, color: Colors.red),
            title: const Text('メールの取得結果を見る'),
            subtitle: const Text('取り込んだ明細の確認・手動取得'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              viewRoute((_) => const GmailScreen()),
            ),
          ),
          const Divider(),
          const _SectionHeader('支払い・収入の設定'),
          ListTile(
            leading: const Icon(Icons.work, color: Colors.blue),
            title: const Text('勤務先の管理'),
            subtitle: const Text('バイト先・時給・交通費・各種手当の登録'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              viewRoute((_) => const WorkplaceListScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.credit_card, color: Colors.red),
            title: const Text('カードの締め日・引き落とし日'),
            subtitle: const Text('カレンダー表示と、引き落としのお知らせに使います'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showCardDaysSheet(context),
          ),
          ListTile(
            leading: const Icon(Icons.percent, color: Colors.deepOrange),
            title: const Text('カードの金利設定'),
            subtitle: const Text('分割払いに使う年率を設定'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CardSettingsScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.savings, color: Colors.teal),
            title: const Text('予算の設定'),
            subtitle: const Text('カテゴリ別の月予算と超過チェック'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const BudgetScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined, color: Colors.indigo),
            title: const Text('シフト画像の読み取り（Gemini）'),
            subtitle: Text(gemini.value ?? 'APIキーとモデルの設定'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await showGeminiSettingsSheet(context);
              // 💡 閉じたらキー・モデルの説明を読み直す
              if (context.mounted) ref.invalidate(geminiSummaryProvider);
            },
          ),
          const Divider(),
          const _SectionHeader('表示・通知'),
          ListTile(
            leading: const Icon(Icons.palette, color: Colors.deepPurple),
            title: const Text('アプリの背景色'),
            subtitle: Text('現在: ${backgroundThemeByKey(s.backgroundTheme).label}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showBackgroundPicker(context, ref, s.backgroundTheme),
          ),
          ListTile(
            leading: const Icon(Icons.dashboard_customize_outlined, color: Colors.pink),
            title: const Text('ホームの並びと表示'),
            subtitle: const Text('出すカードと順番を、この端末だけで変える'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const HomeLayoutScreen())),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.calendar_month, color: Colors.pink),
            title: const Text('翌々月の予想残高を表示'),
            subtitle: const Text('残高画面に翌々月末の予想も表示する'),
            value: s.showMonthAfterNext,
            onChanged: (v) => ref.read(settingsActionsProvider).setShowMonthAfterNext(v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.wallet, color: Colors.brown),
            title: const Text('財布の現金を使う'),
            subtitle: const Text('残高画面に「財布の現金」を表示する（口座の予想残高には入れません）'),
            value: s.showWalletCash,
            onChanged: (v) => ref.read(settingsActionsProvider).setShowWalletCash(v),
          ),
          // 💡 Googleカレンダーへ書き出す。iPhone/Macの純正カレンダーには、
          //   端末側でGoogleアカウントを追加すれば自動的に届く。
          SwitchListTile(
            secondary: const Icon(Icons.event_available, color: Colors.red),
            title: const Text('Googleカレンダーに自動連携'),
            subtitle: const Text(
                'シフト・予定・給料日・引き落とし日を「ポケットメイド」カレンダーへ書き出し'),
            value: s.calendarAutoSync,
            onChanged: (v) async {
              final actions = ref.read(settingsActionsProvider);
              if (v && !await _ensureGoogle(context, actions)) return;
              if (!context.mounted) return;
              if (v) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('カレンダーへ同期中...')),
                );
              }
              final r = await actions.setCalendarAutoSync(v);
              if (r == null || !context.mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: Text(r.message),
                  duration: Duration(seconds: r.ok ? 4 : 8),
                ));
            },
          ),
          // 💡 通知はカレンダーの通知として届く（アプリを閉じていても届く）
          if (s.calendarAutoSync) ...[
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined,
                  color: Colors.indigo),
              title: const Text('シフトの通知'),
              subtitle: Text(shiftReminderLabel(s.shiftReminder)),
              onTap: () => _pickShiftReminder(context, ref, s.shiftReminder),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.warning_amber, color: Colors.orange),
              title: const Text('残高不足の通知'),
              subtitle: const Text('引き落としで足りなくなる見込みの日の3日前と前日の9時に通知'),
              value: s.shortfallAlerts,
              onChanged: (v) => ref.read(settingsActionsProvider).setShortfallAlerts(v),
            ),
          ],
          if (s.calendarAutoSync)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'iPhoneやMacの純正カレンダーにも出したいときは、端末の設定で'
                'Googleアカウントを追加してください（アプリ側の設定は不要です）。',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ),
          // 💡 端末アプリ版だけ。Web版の通知はGoogleカレンダーの通知で届く（上の項目）。
          if (!kIsWeb) ...[
            ListTile(
              leading: const Icon(Icons.notifications_active, color: Colors.orange),
              title: const Text('メイドの通知を許可'),
              subtitle: const Text('支払い・Todoのリマインダーを受け取る'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final message = await ref.read(settingsActionsProvider).requestNotificationPermission();
                if (context.mounted) _show(context, message);
              },
            ),
            ListTile(
              leading: const Icon(Icons.warning_amber, color: Colors.red),
              title: const Text('残高不足チェック'),
              subtitle: const Text('今月末がマイナスなら通知でお知らせ'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final message = await ref.read(settingsActionsProvider).checkShortage();
                if (context.mounted) _show(context, message);
              },
            ),
          ],
          const Divider(),
          const _SectionHeader('セキュリティ'),
          const PasscodeSettings(),
          const Divider(),
          const _SectionHeader('データ管理'),
          ListTile(
            leading: const Icon(Icons.backup, color: Colors.blueGrey),
            title: const Text('データのバックアップ'),
            subtitle: const Text('エクスポート（JSON/CSV）・インポート'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showBackupSheet(context),
          ),
          if (!kIsWeb)
          SwitchListTile(
            secondary: const Icon(Icons.cloud_done, color: Colors.teal),
            title: const Text('自動バックアップ'),
            subtitle: Text(s.autoBackupLabel),
            value: s.autoBackupEnabled,
            onChanged: (v) => ref.read(settingsActionsProvider).setAutoBackupEnabled(v),
          ),
          if (!kIsWeb)
          ListTile(
            leading: const Icon(Icons.restore, color: Colors.orange),
            title: const Text('バックアップから復元'),
            subtitle: const Text('自動保存されたバックアップ一覧'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showRestoreBackupSheet(context),
          ),
          const Divider(),
          // 💡 普段は使わない項目（取り込み直し・解析の確認）。長い一覧に混ぜると
          //   普段の設定が探しにくいので、開いたときだけ出す。
          ExpansionTile(
            leading: const Icon(Icons.build_outlined, color: Colors.grey),
            title: const Text('詳細設定'),
            subtitle: const Text('取り込み直し・解析の確認など（普段は不要）'),
            children: [
              ListTile(
                dense: true,
                leading: const Icon(Icons.cleaning_services, color: Colors.grey),
                title: const Text('メールの解析キャッシュを消す'),
                subtitle: const Text('取り込み内容がおかしいときに。次回の更新が遅くなります'),
                onTap: () async {
                  await ref.read(settingsActionsProvider).clearMailCache();
                  if (context.mounted) _show(context, 'キャッシュを消しました');
                },
              ),
              ListTile(
                leading: const Icon(Icons.history, color: Colors.indigo),
                title: const Text('過去2年分をすべて取り込み直す'),
                subtitle: const Text('時間がかかります（漏れた過去分もまとめて取得）'),
                onTap: () => _fetchMails(context, ref, '全期間を取得中... 少し時間がかかります', full: true),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 楽天メールの中身を確認'),
                subtitle: const Text('最新の楽天メール本文を表示'),
                onTap: () => _showDebug(context, '楽天メール 生テキスト',
                    () => ref.read(settingsActionsProvider).mailRawBody('from:rakuten-card.co.jp カード利用のお知らせ')),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 Amazonの取得状況を確認'),
                subtitle: const Text('発送・注文メール件数と抽出結果を表示'),
                onTap: () => _showDebug(context, 'Amazon 取得状況', ref.read(settingsActionsProvider).amazonMailSummary),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 アプリ内のAmazon登録状況'),
                subtitle: const Text('取り込み後にアプリへ残っているAmazon明細'),
                onTap: () {
                  final report = ref.read(settingsActionsProvider).amazonInAppReport();
                  _showDebug(context, 'アプリ内Amazon', () async => report);
                },
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 Amazon発送メールの中身を確認'),
                subtitle: const Text('最新の発送メール本文を表示'),
                onTap: () => _showDebug(context, 'Amazon発送 生テキスト',
                    () => ref.read(settingsActionsProvider).mailRawBody('from:shipment-tracking@amazon.co.jp')),
              ),
            ],
          ),
          const Divider(),
          // 💡 「直したのに反映されない」がキャッシュのせいか判断できるように、
          //   今動いているビルドを表示する。
          ListTile(
            dense: true,
            leading: const Icon(Icons.info_outline, color: Colors.grey),
            title: const Text('バージョン', style: TextStyle(fontSize: 14)),
            subtitle: Text(buildLabel, style: const TextStyle(fontSize: 12)),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.receipt_long, color: Colors.grey),
            title: const Text('動作の記録', style: TextStyle(fontSize: 14)),
            subtitle: const Text('保存・メールの確認・同期が、いつうまくいったか', style: TextStyle(fontSize: 12)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, viewRoute((_) => const EventLogScreen())),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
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
  if (context.mounted) _toast(context, error);
  return false;
}

void _show(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

// 前の一言を消してから出す（実行中の「取得中...」などを残さない）
void _toast(BuildContext context, String message) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

// 連携済みなら true。未連携ならその場で連携を求める（ボタン操作から呼ぶこと）。
// 💡 ページを移動して連携する途中は知らせない（このあとページが切り替わる）
Future<bool> _ensureGoogle(BuildContext context, SettingsActions actions) async {
  final r = await actions.ensureGoogle();
  if (r == GoogleConnectResult.failed && context.mounted) {
    _toast(context, 'Googleとの連携が必要です。ポップアップがブロックされていないか確認してください。');
  }
  return r == GoogleConnectResult.connected;
}

// カード利用のメールを取り込む（許可が無ければ、この操作の中で求めてからもう一度。ViewModel の窓口が行う）
Future<void> _fetchMails(BuildContext context, WidgetRef ref, String progress, {bool full = false}) async {
  final actions = ref.read(settingsActionsProvider);
  _show(context, progress);
  final message = await actions.fetchMails(full: full);
  if (context.mounted) _toast(context, message);
}

// 🔧 デバッグ情報をダイアログ表示（パーサー調整用）
Future<void> _showDebug(BuildContext context, String title, Future<String> Function() load) async {
  showDialog(
    context: context,
    builder: (_) => const AlertDialog(content: Center(child: Padding(
      padding: EdgeInsets.all(24), child: CircularProgressIndicator()))),
  );
  final raw = await load();
  if (!context.mounted) return;
  Navigator.pop(context); // ローディングを閉じる
  showDialog(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(child: SelectableText(raw)),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: raw));
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('コピーしました')));
          },
          child: const Text('コピー'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる')),
      ],
    ),
  );
}

// 背景色（グラデーション）を選ぶ
void _showBackgroundPicker(BuildContext context, WidgetRef ref, String current) {
  final actions = ref.read(settingsActionsProvider);
  showAppSheet(context, (_) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('アプリの背景色', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 4,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.8,
              children: kBackgroundThemes.map((t) {
                final selected = t.key == current;
                return GestureDetector(
                  onTap: () {
                    actions.setBackgroundTheme(t.key);
                    Navigator.pop(context);
                  },
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: t.colors,
                          ),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? Colors.pink : Colors.grey.shade300,
                            width: selected ? 3 : 1,
                          ),
                        ),
                        child: selected
                            ? const Icon(Icons.check, color: Colors.pink)
                            : null,
                      ),
                      const SizedBox(height: 4),
                      Text(t.label, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    ),
  );
}

// 取り返しがつかない操作の確認
Future<bool?> _confirm(BuildContext context, String title, String body) {
  return showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('実行する'),
        ),
      ],
    ),
  );
}

Future<void> _pickShiftReminder(BuildContext context, WidgetRef ref, ShiftReminder current) async {
  final actions = ref.read(settingsActionsProvider);
  final picked = await showAppSheet<ShiftReminder>(
    context,
    (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text('シフトの通知',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            'Googleカレンダーの通知として届きます（アプリを閉じていても届きます）。'
            'まだ始まっていないシフトにも反映します。',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ),
        for (final m in ShiftReminder.values)
          ListTile(
            title: Text(shiftReminderLabel(m)),
            trailing: m == current
                ? const Icon(Icons.check, color: Colors.indigo)
                : null,
            onTap: () => Navigator.pop(ctx, m),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  await actions.setShiftReminder(picked);
}

// 💡 設定の区切りの見出し（用途別に分けて、普段の設定を探しやすくする）
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.note});
  final String title;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(note!,
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ),
        ],
      ),
    );
  }
}
