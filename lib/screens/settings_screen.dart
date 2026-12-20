import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../app_state.dart';
import '../build_info.dart';
import '../drive_sync.dart';
import '../widgets/drive_sync_dialog.dart';
import '../widgets/google_account_tile.dart';
import '../widgets/passcode_settings.dart';
import '../background_themes.dart';
import '../notification_service.dart';
import '../gmail_service.dart';
import '../gmail_sync.dart';
import '../ui/features/gmail/widgets/gmail_screen.dart';
import '../ui/features/backup/widgets/backup_sheets.dart';
import '../ui/features/cards/widgets/card_days_sheet.dart';
import '../ui/features/cards/widgets/card_settings_screen.dart';
import '../ui/features/workplaces/widgets/workplace_list_screen.dart';
import '../ui/features/budget/widgets/budget_screen.dart';
import '../widgets/app_sheet.dart';
import '../google_calendar_sync.dart';
import '../gemini_client.dart';
import '../widgets/gemini_settings_sheet.dart';
import '../money_format.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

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

  String _fmtDt(DateTime dt) => DateFormat('M/d HH:mm').format(dt);

  // 背景色（グラデーション）を選ぶ
  void _showBackgroundPicker(BuildContext context, AppState appState) {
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
                  final selected = t.key == appState.backgroundTheme;
                  return GestureDetector(
                    onTap: () {
                      appState.setBackgroundTheme(t.key);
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

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('設定'),
      ),
      body: ListView(
        children: [
          _SectionHeader('Google連携と同期', note: 'メールの取り込みとドライブ同期は、同じGoogleアカウントを使います。'),
          // 連携はここ1か所（Gmail取込とドライブ同期で共用）
          const GoogleAccountTile(),
          SwitchListTile(
            secondary: const Icon(Icons.login, color: Colors.lightBlue),
            title: const Text('起動時にログインを求める'),
            subtitle: const Text(
                'ログインするとドライブから自分のデータが出てきます',
                style: TextStyle(fontSize: 12)),
            value: appState.requireGoogleLogin,
            onChanged: (v) async {
              if (v && !await ensureGoogleConnected(context)) return;
              await appState.setRequireGoogleLogin(v);
            },
          ),
          // 💡 端末をまたいでデータを持ち回るための同期。
          //   保存先はDriveのアプリ専用フォルダ（他のファイルには触れない）。
          SwitchListTile(
            secondary: const Icon(Icons.cloud_sync, color: Colors.lightBlue),
            title: const Text('Googleドライブと同期'),
            subtitle: Text(appState.driveSyncEnabled
                ? '最終同期: ${appState.driveSyncedAt == null ? 'まだ' : DateFormat('M/d HH:mm').format(appState.driveSyncedAt!)}'
                : 'iPhone・iPad・Macで同じデータを使う'),
            value: appState.driveSyncEnabled,
            onChanged: (v) async {
              // 💡 未連携のままONにしても同期できないので、ここで連携まで済ませる
              if (v && !await ensureGoogleConnected(context)) return;
              await appState.setDriveSyncEnabled(v);
              if (v && context.mounted) await runDriveSync(context, appState);
            },
          ),
          if (appState.driveSyncEnabled) ...[
            ListTile(
              dense: true,
              leading: const Icon(Icons.sync, color: Colors.lightBlue),
              title: const Text('今すぐ同期'),
              subtitle: const Text('新しい方に合わせる（両方変わっていたら選べます）'),
              onTap: () async {
                if (!await ensureGoogleConnected(context)) return;
                if (context.mounted) await runDriveSync(context, appState);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.help_outline, color: Colors.lightBlue),
              title: const Text('同期の状態を確認'),
              subtitle: const Text('データが出てこないときはここを見てください'),
              onTap: () => _showDebug(context, '同期の状態',
                  () => DriveSync.instance.diagnose(appState)),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.cloud_download, color: Colors.blueGrey),
              title: const Text('ドライブの内容で置き換える'),
              subtitle: const Text('この端末のデータは消えます'),
              onTap: () async {
                if (!await ensureGoogleConnected(context)) return;
                if (!context.mounted) return;
                final ok = await _confirm(context, 'ドライブの内容で置き換える',
                    'この端末のデータはすべて消えて、ドライブの内容になります。');
                if (ok != true) return;
                final r = await DriveSync.instance.pullNow(appState);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(r.state == DriveSyncState.error
                          ? r.message
                          : 'ドライブの内容にしました')));
                }
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.cloud_upload, color: Colors.blueGrey),
              title: const Text('この端末の内容で上書きする'),
              subtitle: const Text('ドライブのデータは消えます'),
              onTap: () async {
                if (!await ensureGoogleConnected(context)) return;
                if (!context.mounted) return;
                final ok = await _confirm(context, 'この端末の内容で上書きする',
                    'ドライブにある内容はすべて消えて、この端末の内容になります。');
                if (ok != true) return;
                final r = await DriveSync.instance.pushNow(appState);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(r.state == DriveSyncState.error
                          ? r.message
                          : 'ドライブへ保存しました')));
                }
              },
            ),
          ],
          ListTile(
            leading: const Icon(Icons.sync, color: Colors.red),
            title: const Text('カード利用メールを今すぐ取得'),
            subtitle: const Text('先月＋今月の差分をすばやく取り込み'),
            onTap: () async {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('取得中...')),
              );
              var result = await syncGmail(appState);
              // 許可が無ければこの場で求めてから再試行（ポップアップは操作中のみ開ける）
              if (result.needsPermission &&
                  await GmailService.instance.requestGmailAccess()) {
                result = await syncGmail(appState);
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(content: Text(result.message)));
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.mail, color: Colors.red),
            title: const Text('メールの取得結果を見る'),
            subtitle: const Text('取り込んだ明細の確認・手動取得'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const GmailScreen()),
            ),
          ),
          const Divider(),
          _SectionHeader('支払い・収入の設定'),
          ListTile(
            leading: const Icon(Icons.work, color: Colors.blue),
            title: const Text('勤務先の管理'),
            subtitle: const Text('バイト先・時給・交通費・各種手当の登録'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const WorkplaceListScreen()),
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
            subtitle: Text(GeminiClient.instance.hasKey
                ? 'APIキー設定済み・モデル: ${GeminiClient.instance.model}'
                : 'APIキーとモデルの設定'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showGeminiSettingsSheet(context),
          ),
          const Divider(),
          _SectionHeader('表示・通知'),
          ListTile(
            leading: const Icon(Icons.palette, color: Colors.deepPurple),
            title: const Text('アプリの背景色'),
            subtitle: Text('現在: ${backgroundThemeByKey(appState.backgroundTheme).label}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showBackgroundPicker(context, appState),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.calendar_month, color: Colors.pink),
            title: const Text('翌々月の予想残高を表示'),
            subtitle: const Text('残高画面に翌々月末の予想も表示する'),
            value: appState.showMonthAfterNext,
            onChanged: (v) => appState.setShowMonthAfterNext(v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.wallet, color: Colors.brown),
            title: const Text('財布の現金を使う'),
            subtitle: const Text('残高画面に「財布の現金」を表示する（口座の予想残高には入れません）'),
            value: appState.showWalletCash,
            onChanged: (v) => appState.setShowWalletCash(v),
          ),
          // 💡 Googleカレンダーへ書き出す。iPhone/Macの純正カレンダーには、
          //   端末側でGoogleアカウントを追加すれば自動的に届く。
          SwitchListTile(
            secondary: const Icon(Icons.event_available, color: Colors.red),
            title: const Text('Googleカレンダーに自動連携'),
            subtitle: const Text(
                'シフト・予定・給料日・引き落とし日を「ポケットメイド」カレンダーへ書き出し'),
            value: appState.calendarAutoSync,
            onChanged: (v) async {
              if (v && !await ensureGoogleConnected(context)) return;
              if (!context.mounted) return;
              if (v) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('カレンダーへ同期中...')),
                );
              }
              final ok = await appState.setCalendarAutoSync(v);
              if (context.mounted && v) {
                final sync = appState.calendarSync;
                final why = sync is GoogleCalendarSync ? sync.lastError : null;
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(
                    content: Text(ok
                        ? 'Googleカレンダーに連携しました'
                        : (why ?? 'カレンダーに連携できませんでした')),
                    duration: Duration(seconds: ok ? 4 : 8),
                  ));
              }
            },
          ),
          // 💡 通知はカレンダーの通知として届く（アプリを閉じていても届く）
          if (appState.calendarAutoSync) ...[
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined,
                  color: Colors.indigo),
              title: const Text('シフトの通知'),
              subtitle: Text(_shiftReminderLabel(appState.shiftReminder)),
              onTap: () => _pickShiftReminder(context, appState),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.warning_amber, color: Colors.orange),
              title: const Text('残高不足の通知'),
              subtitle: const Text('引き落としで足りなくなる見込みの日の3日前と前日の9時に通知'),
              value: appState.shortfallAlerts,
              onChanged: (v) => appState.setShortfallAlerts(v),
            ),
          ],
          if (appState.calendarAutoSync)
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
                final granted = await NotificationService.instance.requestPermission();
                if (granted) {
                  await NotificationService.instance.rescheduleAll(appState);
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(granted ? '通知を許可しました 🔔' : '通知が許可されませんでした')),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.warning_amber, color: Colors.red),
              title: const Text('残高不足チェック'),
              subtitle: const Text('今月末がマイナスなら通知でお知らせ'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final balance = appState.thisMonthBalance;
                if (balance < 0) {
                  await NotificationService.instance.notifyShortage(balance);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('残高不足の通知を送りました ⚠')),
                    );
                  }
                } else {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('今月末の予想残高は ¥${yenNum(balance)} です 👍')),
                    );
                  }
                }
              },
            ),
          ],
          const Divider(),
          _SectionHeader('セキュリティ'),
          const PasscodeSettings(),
          const Divider(),
          _SectionHeader('データ管理'),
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
            subtitle: Text(appState.lastAutoBackupAt != null
                ? '最終: ${_fmtDt(appState.lastAutoBackupAt!)}'
                : '1日1回、アプリ内に自動保存'),
            value: appState.autoBackupEnabled,
            onChanged: (v) => appState.setAutoBackupEnabled(v),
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
                  await GmailService.instance.clearCache();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('キャッシュを消しました')),
                    );
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.history, color: Colors.indigo),
                title: const Text('過去2年分をすべて取り込み直す'),
                subtitle: const Text('時間がかかります（漏れた過去分もまとめて取得）'),
                onTap: () async {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('全期間を取得中... 少し時間がかかります')),
                  );
                  var result = await syncGmail(appState, full: true);
                  // 許可が無ければこの場で求めてから再試行（ポップアップは操作中のみ開ける）
                  if (result.needsPermission &&
                      await GmailService.instance.requestGmailAccess()) {
                    result = await syncGmail(appState, full: true);
                  }
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(result.message)));
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 楽天メールの中身を確認'),
                subtitle: const Text('最新の楽天メール本文を表示'),
                onTap: () => _showDebug(context, '楽天メール 生テキスト',
                    () => GmailService.instance.debugRawBody('from:rakuten-card.co.jp カード利用のお知らせ')),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 Amazonの取得状況を確認'),
                subtitle: const Text('発送・注文メール件数と抽出結果を表示'),
                onTap: () => _showDebug(context, 'Amazon 取得状況',
                    () => GmailService.instance.debugAmazonSummary()),
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 アプリ内のAmazon登録状況'),
                subtitle: const Text('取り込み後にアプリへ残っているAmazon明細'),
                onTap: () {
                  final amzn = appState.payments.where((p) => p.cardName == 'Amazonマスター').toList()
                    ..sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
                  final sb = StringBuffer()
                    ..writeln('全支払い: ${appState.payments.length}件')
                    ..writeln('Amazonマスター: ${amzn.length}件')
                    ..writeln('────────────');
                  for (final p in amzn.take(60)) {
                    sb.writeln('${p.paymentDate.toString().substring(0, 10)}  ¥${yenNum(p.amount)}  ${p.note}');
                  }
                  _showDebug(context, 'アプリ内Amazon', () async => sb.toString());
                },
              ),
              ListTile(
                leading: const Icon(Icons.bug_report, color: Colors.indigo),
                title: const Text('🔧 Amazon発送メールの中身を確認'),
                subtitle: const Text('最新の発送メール本文を表示'),
                onTap: () => _showDebug(context, 'Amazon発送 生テキスト',
                    () => GmailService.instance.debugRawBody('from:shipment-tracking@amazon.co.jp')),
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
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

String _shiftReminderLabel(ShiftReminder m) {
  switch (m) {
    case ShiftReminder.calendarDefault:
      return 'カレンダーの既定のまま';
    case ShiftReminder.none:
      return '通知しない';
    case ShiftReminder.hourBefore:
      return '開始の1時間前';
    case ShiftReminder.eveningBefore:
      return '前日の21時';
    case ShiftReminder.both:
      return '前日の21時と、開始の1時間前';
  }
}

Future<void> _pickShiftReminder(BuildContext context, AppState appState) async {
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
            title: Text(_shiftReminderLabel(m)),
            trailing: m == appState.shiftReminder
                ? const Icon(Icons.check, color: Colors.indigo)
                : null,
            onTap: () => Navigator.pop(ctx, m),
          ),
      ],
    ),
  );
  if (picked == null || picked == appState.shiftReminder) return;
  await appState.setShiftReminder(picked);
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
