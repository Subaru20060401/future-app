// 自動の同期の段取り（Phase 6d。設計 docs/architecture-plan.md §6）。
//   Google・ブラウザ・端末は偽物。時間はテストの時計で進める（t.pump）。データは架空。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/event_log.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:my_counter_app/app/sync/editing_session.dart';
import 'package:my_counter_app/app/sync/gmail_sync.dart';
import 'package:my_counter_app/app/sync/sync_coordinator.dart';
import 'package:my_counter_app/app/sync/sync_status.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/gmail_service.dart' show GoogleAccessState, ParsedPayment;
import 'package:shared_preferences/shared_preferences.dart';

import '../gmail_sync_safety_test.dart' show FakeGmail, auto, mail;
import '../support/fake_browser.dart';
import '../support/fake_calendar.dart';
import '../support/fake_drive.dart';
import '../support/fake_sync.dart';
import '../support/test_app.dart';

/// 失敗・連携切れを指定できる Gmail。ページを移動してよいと言われたかも残す
class _Gmail extends FakeGmail {
  _Gmail(this.auth);
  final FakeAuth auth;
  Object? error;
  bool usable = true;
  final mayLeave = <bool>[];

  @override
  Future<GoogleAccessState> ensureAccess() async {
    mayLeave.add(auth.policy());
    return usable ? GoogleAccessState.ready : GoogleAccessState.needsInteraction;
  }

  @override
  Future<List<ParsedPayment>> fetchCardPayments({DateTime? since}) async {
    final list = await super.fetchCardPayments(since: since);
    if (error != null) throw error!;
    return list;
  }
}

/// いつも真ん中（再試行の時刻のずれを無くす）
class _Middle implements Random {
  @override
  double nextDouble() => 0.5;
  @override
  bool nextBool() => true;
  @override
  int nextInt(int max) => 0;
}

class _World {
  _World(this.t);
  final WidgetTester t;
  final auth = FakeAuth();
  final network = FakeNetwork();
  final editing = EditingSession();
  final drive = FakeDriveStore();
  final calendar = FakeCalendar();
  late final gmail = _Gmail(auth);
  late HouseholdSession session;
  late DriveSync driveSync;
  late SyncCoordinator sync;
  Duration skew = Duration.zero;

  DateTime now() => kTestNow.add(t.binding.clock.now().difference(DateTime.utc(2015)) + skew);

  SyncStatus get status => sync.status.value;
  int get mails => gmail.cardCalls.length;

  Future<void> boot({bool drive = true, HouseholdSession? on, bool start = true}) async {
    if (on == null) SharedPreferences.setMockInitialValues({});
    session = on ?? HouseholdSession(clock: now);
    if (on == null) await session.load();
    // 初回のメールの取得は済んでいる（済んだ印も、ほかの端末と共有する変更なので）
    session.store.transact('準備', (tx) => tx.data.gmailFirstSyncDone = true);
    await finish(session.store.drain());
    if (drive) session.driveSyncRecord.debugSet(enabled: true);
    session.calendarExport.hook = calendar;
    driveSync = DriveSync.withStore(this.drive);
    sync = SyncCoordinator(
      session: session,
      gmail: GmailSync(session, gmail),
      drive: driveSync,
      auth: auth,
      network: network,
      editing: editing,
      random: _Middle(),
    );
    addTearDown(sync.dispose);
    if (start) await this.start();
  }

  Future<void> start() async {
    unawaited(sync.start());
    await flush();
  }

  Future<void> wait(Duration d) => t.pump(d);

  /// すぐ始まる処理（0 秒のタイマーも）を進める
  Future<void> flush() => t.pump(Duration.zero);

  /// 端末の保存・鍵の待ちを進めながら、終わるまで待つ
  Future<T> finish<T>(Future<T> f) async {
    var done = false;
    f.whenComplete(() => done = true).ignore();
    while (!done) {
      await flush();
    }
    return f;
  }

  Future<void> edit(int balance) async {
    session.balanceRepository.updateBalance(balance);
    await flush();
  }

  /// 別の端末が、いまのドライブの中身を見たうえで残高を変えた
  Future<void> otherDevice(int balance, {void Function(Map<String, dynamic> json)? edit}) async {
    final remote = drive.remote!;
    final m = jsonDecode(remote.json) as Map<String, dynamic>..['currentBalance'] = balance;
    edit?.call(m);
    final seen = {...?((remote.lineage as Map?)?['seen'] as Map?)?.cast<String, int>(), 'other': ++_other};
    drive.put(DriveSnapshot(
      updatedAt: now().add(const Duration(seconds: 1)),
      device: '別の端末',
      json: jsonEncode(m),
      lineage: {'writer': 'other', 'seq': _other, 'seen': seen},
    ));
  }

  int _other = 0;
  int get balance => session.store.state.currentBalance;
  int get driveBalance => (jsonDecode(drive.remote!.json) as Map)['currentBalance'] as int;
}

void main() {
  late _World w;
  void sync(String name, Future<void> Function(WidgetTester t) body) => testWidgets(name, (t) async {
        w = _World(t);
        await body(t);
        w.sync.stop(); // タイマーが残っていれば、テストの終わりの確認で落ちる
      });

  group('動作の記録', () {
    List<(LogKind, LogResult, int)> log({LogKind? of}) => [
          for (final e in w.session.eventLog.entries)
            if (of == null ? e.kind != LogKind.startup : e.kind == of) (e.kind, e.result, e.times),
        ];

    sync('送った・確認した・取り込んだ・両方変わっていた、をそれぞれ残す', (t) async {
      await w.boot();
      expect(log(), [(LogKind.driveSend, LogResult.ok, 1), (LogKind.drive, LogResult.ok, 1), (LogKind.mail, LogResult.ok, 1)]);
      await w.wait(const Duration(minutes: 2));
      expect(log(of: LogKind.drive), [(LogKind.drive, LogResult.ok, 2)], reason: '同じ結果はまとめる');
      await w.otherDevice(4321);
      await w.wait(const Duration(minutes: 2));
      expect(w.balance, 4321);
      expect(log(of: LogKind.driveReceive), [(LogKind.driveReceive, LogResult.ok, 1)]);
      await w.otherDevice(1);
      await w.edit(2);
      await w.wait(const Duration(minutes: 2));
      expect(log(of: LogKind.drive).last, (LogKind.drive, LogResult.conflict, 1));
      expect(log(of: LogKind.driveSend), hasLength(1), reason: '選ぶまで送らない');
    });

    sync('失敗は理由ごとに残す。失敗の文（メールの中身などが混じりうる）は残さない', (t) async {
      await w.boot(drive: false);
      for (final (error, result) in [
        ('ClientException: Failed to fetch 山田 12,345円', LogResult.network),
        ('403 quotaExceeded 山田', LogResult.busy),
        ('insufficient scope 山田', LogResult.auth),
        ('なにか 山田', LogResult.other),
      ]) {
        w.gmail.error = error;
        await w.sync.syncNow();
        expect(log(of: LogKind.mail).last, (LogKind.mail, result, 1), reason: error);
      }
      w.gmail.error = null;
      await w.sync.syncNow();
      expect(log(of: LogKind.mail).last, (LogKind.mail, LogResult.ok, 1));
      await w.finish(w.session.store.drain());
      final stored = (await SharedPreferences.getInstance()).getString(EventLog.kKey)!;
      expect(stored, isNot(anyOf(contains('山田'), contains('12,345'), contains('quota'))));
    });
  });

  group('定期の確認', () {
    sync('起動: ドライブ → メール → カレンダーの順。表示中はドライブ 2 分・メール 5 分ごと', (t) async {
      await w.boot(start: false);
      final order = <String>[];
      w.driveSync.results.addListener(() => order.add('ドライブ'));
      w.sync.status.addListener(() {
        if (w.status.gmail.running && order.lastOrNull != 'メール') order.add('メール');
      });
      await w.start();
      expect(order.toSet().toList(), ['ドライブ', 'メール']);
      expect((w.drive.writes, w.mails), (1, 1), reason: 'ドライブにまだ無いので保存する');
      expect((w.status.drive.succeededAt, w.status.gmail.succeededAt), (w.now(), w.now()));
      final heads = w.drive.heads_;
      await w.wait(const Duration(minutes: 1, seconds: 59));
      expect(w.drive.heads_, heads);
      await w.wait(const Duration(seconds: 1));
      expect(w.drive.heads_, heads + 1);
      await w.wait(const Duration(minutes: 3));
      expect(w.mails, 2);
      final mails = w.mails, checks = w.drive.heads_;
      for (var i = 0; i < 60; i++) {
        await w.wait(const Duration(minutes: 1));
      }
      expect((w.mails - mails, w.drive.heads_ - checks), (12, 30), reason: '1 時間');
      expect((w.drive.reads, w.drive.writes), (0, 1), reason: '変わっていなければ、中身は落とさない・書かない');
    });

    sync('隠れている間は通信しない。戻ったら、間隔が空いた分だけすぐ確認する', (t) async {
      await w.boot();
      await w.sync.setVisible(false);
      final before = (w.mails, w.drive.heads_);
      await w.wait(const Duration(hours: 3));
      expect((w.mails, w.drive.heads_), before);
      await w.sync.setVisible(true);
      await w.flush();
      expect((w.mails, w.drive.heads_), (before.$1 + 1, before.$2 + 1));
      // すぐ離れて戻っただけなら、通信しない
      await w.sync.setVisible(false);
      await w.wait(const Duration(seconds: 30));
      await w.sync.setVisible(true);
      await w.sync.setVisible(true);
      await w.flush();
      expect((w.mails, w.drive.heads_), (before.$1 + 1, before.$2 + 1));
    });

    sync('確認の途中で隠れたら・切れたら、終わったあとも次を始めない', (t) async {
      await w.boot();
      for (final (stop, resume) in [
        (() => w.sync.setVisible(false), () => w.sync.setVisible(true)),
        (() async => w.network.online = false, () async => w.network.online = true),
      ]) {
        w.gmail.gate = Completer<void>();
        await w.wait(const Duration(minutes: 5));
        expect(w.status.gmail.running, true);
        await stop();
        w.gmail.gate!.complete();
        w.gmail.gate = null;
        await w.flush();
        expect(w.status.gmail.running, false);
        final before = (w.mails, w.drive.heads_);
        await w.wait(const Duration(hours: 1));
        await w.wait(const Duration(hours: 1));
        expect((w.mails, w.drive.heads_), before);
        await resume();
        await w.flush();
        expect((w.mails, w.drive.heads_), (before.$1 + 1, before.$2 + 1));
      }
    });

    sync('使っていないものは確認しない（連携したことがない・同期が OFF）', (t) async {
      w.auth.signedInOnce = false;
      await w.boot(drive: false);
      await w.wait(const Duration(hours: 1));
      expect((w.mails, w.drive.heads_), (0, 0));
      expect((w.status.gmail.enabled, w.status.drive.enabled), (false, false));
      // 途中で使い始めたら、そこから動く
      w.auth.signedInOnce = true;
      await w.session.driveSyncRecord.setEnabled(true);
      await w.sync.syncNow();
      expect((w.mails, w.drive.writes), (1, 1));
      await w.wait(const Duration(minutes: 5));
      expect(w.mails, 2);
    });

    sync('失敗した後に時計が巻き戻っても、再試行が止まらない', (t) async {
      await w.boot(drive: false);
      w.gmail.error = Exception('Failed to fetch');
      await w.wait(const Duration(minutes: 5));
      w
        ..gmail.error = null
        ..skew = const Duration(days: -2);
      final before = w.mails;
      for (var i = 0; i < 6; i++) {
        await w.wait(const Duration(minutes: 10));
      }
      expect(w.mails, greaterThan(before));
      expect(w.status.gmail.failure, null);
    });

    sync('時計が巻き戻っても止まらない', (t) async {
      await w.boot();
      w.skew = const Duration(days: -2);
      final mails = w.mails;
      await w.wait(const Duration(minutes: 5));
      await w.wait(const Duration(minutes: 5));
      expect(w.mails, greaterThan(mails));
    });

    sync('止めたら（画面が消えたら）、もう何も動かない・見張りも残らない', (t) async {
      await w.boot();
      final listeners = w.session.store.revisionListenerCount;
      await w.edit(1100);
      w.sync.stop();
      expect(w.session.store.revisionListenerCount, listeners - 1);
      final before = (w.mails, w.drive.heads_, w.drive.writes);
      await w.wait(const Duration(hours: 1));
      w.network.online = false;
      w.network.online = true;
      await w.wait(const Duration(hours: 1));
      expect((w.mails, w.drive.heads_, w.drive.writes), before);
      // もう一度出したら、また動く
      await w.start();
      expect(w.driveBalance, 1100);
    });
  });

  group('この端末の変更を送る', () {
    sync('最後の変更から 15 秒でまとめて 1 回送る。取り込んだだけなら送らない（同期の繰り返しにしない）', (t) async {
      await w.boot();
      for (final v in [1100, 1200, 1300]) {
        await w.edit(v);
        expect(w.status.unsent, true);
        await w.wait(const Duration(seconds: 10));
      }
      expect(w.drive.writes, 1);
      await w.wait(const Duration(seconds: 5));
      expect((w.drive.writes, w.driveBalance, w.status.unsent), (2, 1300, false));
      await w.otherDevice(5000);
      await w.wait(const Duration(minutes: 2));
      expect(w.balance, 5000);
      final heads = w.drive.heads_;
      await w.wait(const Duration(seconds: 30));
      expect(w.drive.heads_, heads, reason: '取り込んだだけなら、送るための確認もしない');
      await w.wait(const Duration(minutes: 30));
      expect(w.drive.writes, 2);
      expect(w.status.unsent, false);
    });

    // 設計 §15 S3 の 4: 重ならなかったかを確かめられるまで「最新」と言わない（独立レビュー 4）
    sync('送ったあとの確認ができなければ「確認できた」にしない。確かめられたら元に戻る', (t) async {
      await w.boot();
      final synced = w.status.drive.succeededAt;
      w.drive.noRevisionList = true;
      await w.edit(1100);
      await w.wait(const Duration(seconds: 15));
      expect(w.driveBalance, 1100);
      expect((w.status.drive.unverified, w.status.drive.succeededAt, w.status.drive.failure), (true, synced, null));
      await w.wait(const Duration(minutes: 2));
      expect(w.status.drive.unverified, true);
      w.drive.noRevisionList = false;
      await w.wait(const Duration(minutes: 2));
      expect((w.status.drive.unverified, w.status.drive.succeededAt), (false, w.now()));
      expect(w.drive.writes, 2);
    });

    sync('隠れたら、待っている変更をすぐ送る（隠れたまま閉じられることが多い）', (t) async {
      await w.boot();
      await w.edit(1100);
      await w.sync.setVisible(false);
      await w.flush();
      expect(w.driveBalance, 1100);
    });

    sync('送っている間の変更も、続けて送る', (t) async {
      await w.boot();
      await w.edit(1100);
      final gate = w.drive.writeGate = Completer<void>();
      await w.wait(const Duration(seconds: 15));
      await w.edit(1200);
      await w.wait(const Duration(seconds: 15));
      w.drive.writeGate = null;
      gate.complete();
      await w.flush();
      expect((w.driveBalance, w.status.unsent), (1200, false));
      expect(w.drive.writes, 3);
    });
  });

  group('失敗と再試行', () {
    sync('1 分 → 2 分 → 4 分 …と間隔を空け、最大 30 分。うまくいったら元に戻る', (t) async {
      await w.boot(drive: false);
      w.gmail.error = Exception('ClientException: Failed to fetch');
      await w.wait(const Duration(minutes: 5));
      final waits = <int>[];
      for (var i = 0; i < 8; i++) {
        waits.add(w.status.gmail.retryAt!.difference(w.now()).inMinutes);
        final before = w.mails;
        await w.wait(w.status.gmail.retryAt!.difference(w.now()));
        expect(w.mails, before + 1);
      }
      expect(waits, [1, 2, 4, 8, 16, 30, 30, 30]);
      expect(w.status.gmail.failure, SyncFailure.network);
      final last = w.status.gmail.succeededAt;
      expect(last, isNotNull, reason: '失敗していても、いつまでのデータかは分かる');
      w.gmail.error = null;
      await w.wait(const Duration(minutes: 30));
      expect((w.status.gmail.failure, w.status.gmail.retryAt), (null, null));
      expect(w.status.gmail.succeededAt!.isAfter(last!), true);
    });

    sync('回数の制限なら、5 分から', (t) async {
      await w.boot(drive: false);
      w.gmail.error = Exception('Gmailの取得が混み合っています（403 クォータ超過）。');
      await w.wait(const Duration(minutes: 5));
      expect(w.status.gmail.failure, SyncFailure.busy);
      expect(w.status.gmail.retryAt!.difference(w.now()), const Duration(minutes: 5));
    });

    sync('片方が失敗しても、もう片方は動く。失敗を「最新」と言わない', (t) async {
      await w.boot();
      w.drive.offline = true;
      await w.wait(const Duration(minutes: 5));
      expect(w.status.drive.failure, isNotNull);
      expect((w.status.gmail.failure, w.mails), (null, 2));
    });

    sync('ドライブに送れない間の変更は、再試行に任せる（変更のたびに繰り返さない）。直ったら送る', (t) async {
      await w.boot();
      w.drive.offline = true;
      await w.edit(1100);
      await w.wait(const Duration(seconds: 15));
      final tries = w.drive.heads_;
      await w.edit(1200);
      await w.wait(const Duration(seconds: 15));
      expect(w.drive.heads_, tries);
      expect(w.status.unsent, true);
      w.drive.offline = false;
      await w.wait(const Duration(minutes: 1));
      expect((w.driveBalance, w.status.unsent), (1200, false));
    });

    sync('連携の更新が要るときは、自動では繰り返さない。戻ってきたとき・本人が押したときに試す', (t) async {
      await w.boot(drive: false);
      w.gmail.usable = false;
      await w.wait(const Duration(minutes: 5));
      expect((w.status.gmail.failure, w.status.gmail.retryAt), (SyncFailure.auth, null));
      final tries = w.gmail.mayLeave.length;
      await w.wait(const Duration(hours: 5));
      expect(w.gmail.mayLeave.length, tries);
      w.gmail.usable = true;
      await w.sync.setVisible(false);
      await w.sync.setVisible(true);
      await w.flush();
      expect(w.status.gmail.failure, null);
      w.gmail.usable = false;
      await w.wait(const Duration(minutes: 5));
      w.gmail.usable = true;
      await w.sync.syncNow();
      expect(w.status.gmail.failure, null);
    });

    // ⚠️ 知らせが無いと、連携を更新しても、次に画面へ戻るまで止まったままだった（設定・メールの画面で更新したとき）
    sync('どの画面で連携を更新しても、止まっていた確認をすぐに再開する。解除したら使わない', (t) async {
      await w.boot(drive: false);
      w.gmail.usable = false;
      await w.wait(const Duration(minutes: 5));
      expect(w.status.gmail.failure, SyncFailure.auth);
      w.gmail.usable = true;
      final mails = w.mails;
      w.auth.linkChanges.value++;
      await w.flush();
      expect((w.status.gmail.failure, w.mails), (null, mails + 1));
      w.auth.linkChanges.value++; // うまくいっている間は、続けて通信しない
      await w.flush();
      expect(w.mails, mails + 1);
      w.auth.signedInOnce = false;
      w.auth.linkChanges.value++;
      await w.flush();
      expect(w.status.gmail.enabled, isFalse);
      await w.wait(const Duration(hours: 1));
      expect(w.mails, mails + 1);
    });

    sync('この端末で初めて連携したら、すぐに確認を始める', (t) async {
      w.auth.signedInOnce = false;
      await w.boot(drive: false);
      expect(w.mails, 0);
      w.auth.signedInOnce = true;
      w.auth.linkChanges.value++;
      await w.flush();
      expect(w.mails, 1);
    });

    sync('一部のメールが取れなかったら「最新」にしない。取れた分は反映し、次の定期の確認で直る', (t) async {
      w.gmail.depositThrows = true;
      w.gmail.cards = [mail('楽天カード', 3000, DateTime(2026, 12, 1), 'm1')];
      await w.boot(drive: false);
      expect(w.status.gmail.failure, SyncFailure.incomplete);
      expect(w.session.store.state.payments, hasLength(1));
      w.gmail.depositThrows = false;
      await w.wait(const Duration(minutes: 5));
      expect(w.status.gmail.failure, null);
    });
  });

  group('オフライン', () {
    sync('通信しない。つながったら、すぐに送る・確認する・カレンダーを見直す', (t) async {
      w.network.startOffline();
      await w.boot();
      expect((w.status.online, w.mails, w.drive.heads_), (false, 0, 0));
      await w.edit(1100);
      await w.wait(const Duration(hours: 1));
      expect((w.mails, w.drive.heads_), (0, 0));
      w.network.online = true;
      await w.flush();
      expect((w.status.online, w.mails, w.driveBalance), (true, 1, 1100));
    });

    sync('保存の途中なら、終わるのを待ってから連携を更新する（起動時・戻ったとき）', (t) async {
      await w.boot(drive: false, start: false);
      w.auth.expired = true;
      w.session.balanceRepository.updateBalance(1);
      await w.finish(w.sync.start());
      expect(w.gmail.mayLeave, [true]);
      w.session.balanceRepository.updateBalance(2);
      expect(w.session.store.hasUnsaved, true);
      await w.finish(w.sync.setVisible(true));
      expect(w.auth.restores, 1);
    });

    // ⚠️ つながっていないときにページを移動すると、アプリの代わりに「接続できません」が出る。移動すると、
    //   保存できていない変更（メモリにだけある）も消える（独立レビュー 3）
    sync('つながっていない間・保存できていない変更がある間は、連携の更新のためにページを移動しない', (t) async {
      final browser = FakeBrowser();
      await w.boot(on: await w.finish(browser.open(w.now)), drive: false);
      w.auth.expired = true;
      await w.sync.setVisible(false);
      w.network.online = false;
      await w.wait(const Duration(minutes: 20));
      await w.sync.setVisible(true);
      await w.sync.returnedLocked();
      expect((w.auth.restores, w.auth.policy()), (0, false));
      w.network.online = true;
      browser.storage.failing.add('saved_pending_write');
      w.session.balanceRepository.updateBalance(4321);
      await w.finish(w.session.store.drain());
      await w.sync.setVisible(true);
      await w.sync.returnedLocked();
      expect((w.auth.restores, w.auth.policy()), (0, false));
      browser.storage.failing.clear();
      await w.finish(w.session.retryStorage());
      expect(w.auth.policy(), true);
      await w.sync.returnedLocked();
      expect(w.auth.restores, 1);
    });

    sync('通信の失敗で待っていたものは、つながったらすぐ試す', (t) async {
      await w.boot(drive: false);
      w.gmail.error = Exception('Failed to fetch');
      await w.wait(const Duration(minutes: 5));
      w.network.online = false;
      await w.wait(const Duration(seconds: 10)); // 再試行の時刻（1 分後）より前につながる
      w.gmail.error = null;
      w.network.online = true;
      await w.flush();
      await w.flush();
      expect(w.status.gmail.failure, null);
    });
  });

  group('競合', () {
    sync('両方で変わっていたら、選ぶまで送りも取り込みもしない。選んだら消える', (t) async {
      await w.boot();
      final synced = w.status.drive.succeededAt;
      await w.otherDevice(5000);
      await w.edit(1100);
      await w.wait(const Duration(seconds: 15));
      expect(w.status.choice?.remote?.device, '別の端末');
      expect(w.status.drive.succeededAt, synced, reason: '選ぶまでは「確認できた」時刻を進めない');
      final writes = w.drive.writes;
      await w.wait(const Duration(minutes: 30));
      expect((w.drive.writes, w.balance, w.driveBalance), (writes, 1100, 5000));
      await w.driveSync.pushNow(w.session, over: w.status.choice);
      expect((w.status.choice, w.driveBalance), (null, 1100));
    });
  });

  group('入力の途中', () {
    sync('別の端末の変更は、入力が終わってから取り込む。この端末の変更を送るのは続ける', (t) async {
      await w.boot();
      await w.edit(1100);
      w.editing.begin();
      await w.wait(const Duration(seconds: 15));
      expect(w.driveBalance, 1100);
      await w.otherDevice(5000);
      await w.wait(const Duration(minutes: 10));
      expect((w.balance, w.status.waitingForEditing), (1100, true));
      w.editing.begin(); // 重ねて開いた
      w.editing.end();
      await w.flush();
      expect(w.balance, 1100);
      w.editing.end();
      await w.flush();
      expect((w.balance, w.status.waitingForEditing), (5000, false));
    });

    sync('通信に失敗した後でも、別の端末の変更を待っていることを出す（前の失敗を残さない）', (t) async {
      await w.boot();
      w.drive.offline = true;
      await w.wait(const Duration(minutes: 2));
      expect(w.status.drive.failure, SyncFailure.network);
      w.drive.offline = false;
      await w.otherDevice(5000);
      w.editing.begin();
      await w.wait(const Duration(minutes: 1));
      expect((w.status.drive.failure, w.status.waitingForEditing), (null, true));
    });

    sync('待っている間にこの端末でも変えたら、取り込まずに選んでもらう', (t) async {
      await w.boot();
      await w.otherDevice(5000);
      w.editing.begin();
      await w.wait(const Duration(minutes: 2));
      await w.edit(1100);
      w.editing.end();
      await w.flush();
      expect((w.balance, w.status.choice != null, w.status.waitingForEditing), (1100, true, false));
    });
  });

  group('連携の更新のためのページ移動', () {
    sync('裏の確認・入力の途中では移動しない。起動・戻ったとき・本人が押したときだけ', (t) async {
      await w.boot(drive: false);
      expect(w.gmail.mayLeave, [true], reason: '起動');
      await w.wait(const Duration(minutes: 5));
      expect(w.gmail.mayLeave.last, false, reason: '定期の確認');
      await w.sync.syncNow();
      expect(w.gmail.mayLeave.last, true, reason: '本人が押した');
      expect(w.auth.policy(), true, reason: '設定の画面などから、段取りを通らずに動かしたもの');
      w.editing.begin();
      await w.sync.syncNow();
      expect(w.gmail.mayLeave.last, false, reason: '入力の途中');
      expect(w.auth.policy(), false);
      w.editing.end();
      w.auth.expired = true;
      await w.wait(const Duration(minutes: 20));
      expect(w.auth.restores, 0);
      w.editing.begin();
      await w.sync.returnedLocked();
      expect(w.auth.restores, 0, reason: 'ロックの下に、入力の途中の画面がある');
      w.editing.end();
      w.editing.begin();
      await w.sync.setVisible(false);
      await w.sync.setVisible(true);
      expect(w.auth.restores, 0, reason: '戻ってきたが、入力の途中');
      w.editing.end();
      final mails = w.mails;
      await w.sync.setVisible(false);
      await w.wait(const Duration(minutes: 20));
      await w.sync.setVisible(true);
      await w.flush();
      expect((w.auth.restores, w.mails), (1, mails), reason: 'このあとページが切り替わるので、取得は始めない');
      await w.wait(const Duration(minutes: 20));
      expect(w.mails, mails);
    });
  });

  group('データの入れ替わり', () {
    sync('メールの取得中に別の端末の変更を取り込んだら、古い結果を重ねずに取り直す', (t) async {
      await w.boot();
      final gate = w.gmail.gate = Completer<void>();
      await w.wait(const Duration(minutes: 5)); // メールの取得が止まっている
      final calls = w.mails;
      // 別の端末は、もっと新しいメールの明細を取り込んでいた
      await w.otherDevice(1000, edit: (m) => m['payments'] = [auto('楽天カード', 4000, DateTime(2026, 12, 2), 'm2').toJson()]);
      await w.wait(const Duration(minutes: 1));
      expect(w.session.store.state.payments.map((p) => p.sourceId), ['m2']);
      w.gmail
        ..gate = null
        ..cards = [mail('楽天カード', 4000, DateTime(2026, 12, 2), 'm2')];
      gate.complete();
      await w.flush();
      expect(w.mails, calls + 1);
      expect(w.session.store.state.payments.map((p) => p.sourceId), ['m2']);
    });
  });

  group('別のタブが引き受けた', () {
    sync('止まっている間は通信しない。戻ってきたら読み直して続ける。入力の途中なら自動では引き受けない', (t) async {
      final browser = FakeBrowser();
      final a = await w.finish(browser.open(w.now));
      await w.boot(on: a);
      final b = await w.finish(browser.open(w.now));
      b.balanceRepository.updateBalance(7000);
      await w.finish(b.store.drain());
      await w.flush();
      expect(a.stoppedForOtherTab, true);
      final before = (w.mails, w.drive.heads_);
      await w.wait(const Duration(minutes: 30));
      expect((w.mails, w.drive.heads_), before);
      w.editing.begin();
      await w.finish(w.sync.setVisible(true));
      expect(a.stoppedForOtherTab, true);
      w.editing.end();
      await w.finish(w.sync.setVisible(true));
      expect((a.stoppedForOtherTab, w.balance, w.driveBalance), (false, 7000, 7000));
    });

    // ⚠️ 読み直すと、保存できていない変更は消える。本人が覆いのボタンを押すまで、勝手に捨てない（独立レビュー 1）
    for (final (name, events) in [('気づく前の変更が断られた', false), ('保存に失敗していた', true)]) {
      sync('保存できていない変更があれば、戻ってきただけでは読み直さない: $name', (t) async {
        final browser = FakeBrowser(events: events);
        final a = await w.finish(browser.open(w.now));
        await w.boot(on: a, drive: false);
        if (events) {
          browser.storage.failing.add('saved_pending_write');
          a.balanceRepository.updateBalance(4321);
          await w.finish(a.store.drain());
          browser.storage.failing.clear();
        }
        final b = await w.finish(browser.open(w.now));
        await w.finish(b.store.drain());
        if (!events) a.balanceRepository.updateBalance(4321);
        await w.finish(a.store.drain());
        await w.finish(w.sync.setVisible(true));
        expect((a.stoppedForOtherTab, w.balance), (true, 4321));
        await w.finish(a.continueInThisTab()); // 本人が押した
        expect((a.stoppedForOtherTab, w.balance, a.store.hasUnsaved), (false, 0, false));
      });
    }

    // ⚠️ 入力の画面を開いたまま戻ると、続けるのは覆いのボタンから。定期の確認も、送れなかった変更も、そこから再開する（独立レビュー 2）
    for (final unsent in [false, true]) {
      sync('覆いの「このタブで続ける」を押したら、同期も再開する（${unsent ? '止まる前に送れなかった' : '送るものは無い'}）', (t) async {
        final browser = FakeBrowser();
        final a = await w.finish(browser.open(w.now));
        await w.boot(on: a);
        if (unsent) {
          await w.edit(1100);
          await w.finish(a.store.drain());
        }
        final b = await w.finish(browser.open(w.now));
        await w.finish(b.store.drain());
        final heads = w.drive.heads_;
        await w.wait(const Duration(minutes: 30));
        expect((w.drive.heads_, w.status.drive.failure), (heads, null)); // 止まっている間は、送るのも試さない
        w.editing.begin();
        await w.finish(w.sync.setVisible(true));
        expect(a.stoppedForOtherTab, true);
        await w.finish(a.continueInThisTab());
        w.editing.end();
        final before = w.mails;
        if (unsent) await w.edit(1200); // 何も変えなくても、定期の確認が動き出す
        for (var i = 0; i < 40; i++) {
          await w.wait(const Duration(minutes: 1));
        }
        expect((w.driveBalance, w.status.drive.failure), (unsent ? 1200 : 0, null));
        expect(w.mails, greaterThan(before + 5));
      });
    }
  });

  sync('移動した先から「戻る」で戻ったら、開いたままの画面で続ける', (t) async {
    await w.boot(drive: false);
    w.auth.isRedirecting = true;
    final before = w.mails;
    await w.wait(const Duration(minutes: 10));
    expect(w.mails, before);
    await w.sync.setVisible(true);
    await w.flush();
    expect(w.mails, before + 1);
  });

  group('カレンダーの見直し', () {
    Future<void> withPayday() async {
      await w.boot(drive: false, start: false);
      w.session.store.transact('準備', (tx) {
        tx.data
          ..calendarAutoSync = true
          ..workplaces.add(Workplace(id: 'w1', name: 'カフェ', paydayDay: 25, paydayMonthOffset: 1))
          ..shifts['2026-12-03'] = [
            ShiftData(workplace: 'カフェ', workplaceId: 'w1', hourlyWage: 1200,
                start: DateTime(2026, 12, 3, 10), end: DateTime(2026, 12, 3, 15)),
          ];
      });
      w.calendar.calls.clear();
    }

    int paydays() => w.calendar.calls.where((c) => c.contains('給料日')).length;

    sync('起動したとき。日付が変わったら、内容が変わったものだけ', (t) async {
      await withPayday();
      await w.start();
      expect(paydays(), 1);
      await w.sync.dayChanged();
      expect(paydays(), 1);
      w.session.store.transact('給料日を変えた', (tx) => tx.data.workplaces.first = tx.data.workplaces.first.copyWith(paydayDay: 20));
      await w.sync.dayChanged();
      expect(paydays(), 2);
    });

    sync('オフラインで起動したら、つながったときに', (t) async {
      w.network.startOffline();
      await withPayday();
      await w.start();
      await w.sync.dayChanged();
      expect(paydays(), 0);
      w.network.online = true;
      await w.flush();
      expect(paydays(), 1);
      w.network.online = false;
      w.network.online = true;
      await w.flush();
      expect(paydays(), 1);
    });

    sync('つながっていない間に変わった残高不足の見込みは、つながったら置く・片付ける', (t) async {
      await w.boot(drive: false, start: false);
      w.session.store.transact('準備', (tx) => tx.data
        ..calendarAutoSync = true
        ..currentBalance = 10000
        ..subscriptions.add(Subscription(id: 's1', title: '家賃', amount: 5000, payDay: 25, endMonth: DateTime(2026, 12))));
      await w.start();
      int shortfalls() => w.calendar.calls.where((c) => c.contains('足りない')).length;
      Future<void> offlineEdit(int balance) async {
        w.network.online = false;
        await w.edit(balance);
        await w.wait(const Duration(minutes: 1));
      }

      await offlineEdit(1000);
      expect(shortfalls(), 0);
      w.network.online = true;
      await w.flush();
      expect(shortfalls(), 1);
      await offlineEdit(9000);
      expect(w.calendar.calls.where((c) => c.startsWith('消す')), isEmpty);
      w.network.online = true;
      await w.flush();
      expect(w.calendar.calls.last, '消す: ev0');
      expect(w.session.store.state.specialCalendarIds, isEmpty);
    });
  });

  sync('メールの取得が長引いていても、ドライブの確認と、変更を送るのは続ける', (t) async {
    await w.boot();
    w.gmail.gate = Completer<void>();
    await w.wait(const Duration(minutes: 5));
    expect(w.status.gmail.running, true);
    final heads = w.drive.heads_;
    await w.wait(const Duration(minutes: 1));
    await w.wait(const Duration(minutes: 2));
    expect(w.drive.heads_, heads + 2);
    await w.edit(1100);
    await w.wait(const Duration(seconds: 15));
    expect(w.driveBalance, 1100);
    w.gmail.gate!.complete();
    await w.flush();
    expect(w.status.gmail.running, false);
  });
}
