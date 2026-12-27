// 💡 端末をまたぐドライブ同期（Phase 6b。設計 docs/architecture-plan.md §15 S3・A7、docs/phase6-risks.md P1）。
//   端末ごとに保存（localStorage）を分け、時計もずらし、割り込み・電波の切れ・再起動を起こして、
//   「気づかないうちに別の端末の変更が消える」ことが無いのを確かめる
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/drive_sync_record.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/models/workplace.dart';
import 'package:my_counter_app/data/stores/persistence_engine.dart';
import 'package:my_counter_app/domain/sync/drive_lineage.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/old_app.dart';
import 'support/fake_browser.dart';
import 'support/fake_drive.dart';

DateTime _now = DateTime(2026, 12, 24, 9);

/// 1 台の端末（ブラウザ）。保存・時計・同期の部品を別に持つ
class Device {
  Device(this.name, this.drive, {this.clockOffset = Duration.zero});
  final String name;
  final FakeDriveStore drive;
  final Duration clockOffset;
  final FakeBrowser browser = FakeBrowser();
  late HouseholdSession s;
  late DriveSync sync;

  /// SharedPreferences の書き込み先を、この端末にする（端末をまたぐ操作は、1 つずつ終わらせてから切り替える）
  void use() => SharedPreferencesStorePlatform.instance = browser.storage;

  Future<void> boot() async {
    use();
    s = await browser.open(() => _now.add(clockOffset));
    s.driveSyncRecord.debugSet(enabled: true);
    sync = DriveSync.withStore(drive);
  }

  int get balance => s.store.state.currentBalance;

  Future<void> edit(int balance) async {
    use();
    s.balanceRepository.updateBalance(balance);
    await s.store.drain();
  }

  Future<DriveSyncResult> check() {
    use();
    return sync.check(s);
  }

  Future<DriveSyncResult> push({DriveSyncResult? over, bool force = false}) {
    use();
    return sync.pushNow(s, over: over, force: force);
  }

  Future<DriveSyncResult> pull({DriveSyncResult? basedOn, DriveSyncResult? chosen}) {
    use();
    return sync.pullNow(s, basedOn: basedOn, chosen: chosen);
  }

  /// 判定どおりに 1 回同期する。競合なら [keepLocal] で選ぶ
  Future<DriveSyncState> syncOnce({bool Function(DriveSyncResult r)? keepLocal}) async {
    final r = await check();
    final done = switch (r.state) {
      DriveSyncState.noRemote || DriveSyncState.localNewer => await push(),
      DriveSyncState.remoteNewer => await pull(basedOn: r),
      DriveSyncState.conflict when keepLocal != null => keepLocal(r) ? await push(over: r) : await pull(chosen: r),
      _ => r,
    };
    await s.store.drain();
    return done.state;
  }
}

int _balanceIn(DriveSnapshot s) => (jsonDecode(s.json) as Map)['currentBalance'] as int;

/// 以前の版のアプリが読んで書き戻した中身（知らない項目・系譜が無い）
DriveSnapshot _oldApp(DriveSnapshot from, {int? balance, DateTime? at}) {
  final m = toVersion1(jsonDecode(from.json) as Map<String, dynamic>);
  if (balance != null) m['currentBalance'] = balance;
  return DriveSnapshot(updatedAt: at ?? _now, device: '以前の版', json: jsonEncode(m));
}

/// 公開中の版（58d564a）の端末。lib/drive_sync.dart の decideSyncState・pushNow・pullNow を写した（時刻だけで決め、確かめずに書く）
class OldDevice {
  OldDevice(this.drive, {this.clockOffset = Duration.zero});
  final FakeDriveStore drive;
  final Duration clockOffset;
  DriveSnapshot? _content;
  int balance = 0;
  DateTime? _dataUpdatedAt, _syncedAt, _knownRemoteAt, _last;

  DateTime _issueStamp() {
    final now = _now.add(clockOffset);
    final last = _last;
    return _last = last != null && !now.isAfter(last) ? last.add(const Duration(microseconds: 1)) : now;
  }

  void edit(int v) {
    balance = v;
    _dataUpdatedAt = _issueStamp();
  }

  bool get _localChanged => _dataUpdatedAt != null && (_syncedAt == null || _dataUpdatedAt!.isAfter(_syncedAt!));

  void syncOnce({required bool Function(DriveSnapshot remote) keepLocal}) {
    final remote = drive.remote!;
    if (_knownRemoteAt == null || remote.updatedAt.isAfter(_knownRemoteAt!)) {
      _localChanged && keepLocal(remote) ? _push() : _pull(remote);
    } else if (_localChanged) {
      _push();
    }
  }

  void _pull(DriveSnapshot remote) {
    _syncedAt = _issueStamp();
    _knownRemoteAt = remote.updatedAt;
    _content = remote;
    balance = _balanceIn(remote);
  }

  void _push() {
    final sentAt = _issueStamp();
    drive.put(_oldApp(_content ?? drive.remote!, balance: balance, at: sentAt));
    _syncedAt = _dataUpdatedAt;
    _knownRemoteAt = sentAt;
  }
}

void main() {
  late FakeDriveStore drive;
  setUp(() {
    _now = DateTime(2026, 12, 24, 9);
    drive = FakeDriveStore();
  });

  Future<Device> device(String name, {Duration offset = Duration.zero}) async {
    final d = Device(name, drive, clockOffset: offset);
    await d.boot();
    return d;
  }

  /// A が 1,000 円を保存し、B が取り込んだところまで
  Future<(Device, Device)> twoDevices({Duration offsetB = Duration.zero}) async {
    final a = await device('A');
    await a.edit(1000);
    expect(await a.syncOnce(), DriveSyncState.upToDate);
    final b = await device('B', offset: offsetB);
    expect(await b.syncOnce(), DriveSyncState.upToDate);
    expect(b.balance, 1000);
    return (a, b);
  }

  group('ふだんの同期', () {
    test('変わっていなければ、版を見るだけ（中身を読まない・書かない）。再起動しても同じ', () async {
      final (a, b) = await twoDevices();
      final (reads, writes) = (drive.reads, drive.writes);
      for (final d in [a, b, a, b]) {
        await d.boot();
        final heads = drive.heads_;
        expect((await d.check()).state, DriveSyncState.upToDate);
        expect(drive.heads_ - heads, 1);
      }
      expect((drive.reads, drive.writes), (reads, writes));
    });

    test('2 回続けて保存しても、変えていない端末は確認なしに取り込む（競合にしない）', () async {
      final (a, b) = await twoDevices();
      await a.edit(1100);
      await a.syncOnce();
      await a.edit(1200);
      await a.syncOnce();
      expect(await b.syncOnce(), DriveSyncState.upToDate);
      expect(b.balance, 1200);
    });

    test('時計が 1 日遅れていても進んでいても、お互いの変更に気づく', () async {
      for (final offset in [const Duration(days: -1), const Duration(days: 1)]) {
        drive.files.clear();
        final (a, b) = await twoDevices(offsetB: offset);
        await b.edit(2222);
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        expect((await a.check()).state, DriveSyncState.remoteNewer);
        await a.syncOnce();
        await a.edit(3333);
        await a.syncOnce();
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        expect(b.balance, 3333);
      }
    });

    test('ドライブと同じ中身のファイルを復元した新しい端末は、そろっているとみなす（選ばせない・書かない）', () async {
      final (_, _) = await twoDevices();
      final c = await device('C');
      c.use();
      await c.s.importJson(drive.remote!.json);
      expect((await c.check()).state, DriveSyncState.upToDate);
      await c.edit(1300);
      expect((await c.check()).state, DriveSyncState.localNewer);
    });

    test('変えて元に戻したら、変わっていないのと同じ（書かない）', () async {
      final (a, _) = await twoDevices();
      a.use();
      a.s.balanceRepository.addPlannedIncome(title: '臨時', amount: 1, date: DateTime(2027));
      await a.s.store.drain();
      expect((await a.check()).state, DriveSyncState.localNewer);
      a.s.balanceRepository.removePlannedIncome(a.s.store.state.plannedIncomes.single.id);
      await a.s.store.drain();
      expect((await a.check()).state, DriveSyncState.upToDate);
      expect(await a.push().then((r) => (r.state, drive.writes)), (DriveSyncState.upToDate, 1));
    });

    test('アプリの更新で書き出しの項目が増えた後の最初の判定は、時刻で決める（全部の端末が「変わった」にならない）', () async {
      final (a, _) = await twoDevices();
      Future<DriveSyncState> afterUpdate() async {
        const key = 'flutter.${DriveSyncRecord.kBase}';
        final base = jsonDecode(a.browser.storage.data[key]! as String) as Map;
        a.browser.storage.data[key] = jsonEncode({...base, 'hash': 'v0:以前の形のハッシュ'});
        await a.boot();
        return (await a.check()).state;
      }

      expect(await afterUpdate(), DriveSyncState.upToDate);
      await a.edit(1100);
      expect(await afterUpdate(), DriveSyncState.localNewer);
    });

    test('同時に 2 回保存を頼まれても、1 回しか書かない', () async {
      final (a, _) = await twoDevices();
      await a.edit(1100);
      final writes = drive.writes;
      final r = await Future.wait([a.push(), a.push(), a.check()]);
      expect([for (final x in r) x.state], everyElement(DriveSyncState.upToDate));
      expect(drive.writes - writes, 1);
    });

    test('自動の保存は、書く前にもう一度判定する（向こうが変わっていたら書かない）', () async {
      final (a, b) = await twoDevices();
      await a.edit(1100);
      expect((await a.check()).state, DriveSyncState.localNewer);
      await b.edit(2000);
      await b.syncOnce();
      expect((await a.push()).state, DriveSyncState.conflict);
      expect(_balanceIn(drive.remote!), 2000);
    });
  });

  group('競合', () {
    test('両方変わったら選ぶ。選んだ方がどちらの端末にも残り、もう一度は聞かない', () async {
      for (final keepLocal in [true, false]) {
        drive.files.clear();
        final (a, b) = await twoDevices();
        await b.edit(2000);
        await b.syncOnce();
        await a.edit(3000);
        final r = await a.check();
        expect((r.state, _balanceIn(r.remote!), a.balance), (DriveSyncState.conflict, 2000, 3000));
        expect(await a.syncOnce(keepLocal: (_) => keepLocal), DriveSyncState.upToDate);
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        final want = keepLocal ? 3000 : 2000;
        expect((a.balance, b.balance, _balanceIn(drive.remote!)), (want, want, want));
        await a.boot();
        expect((await a.check()).state, DriveSyncState.upToDate);
      }
    });

    test('選んでいる間に別の端末がまた書いたら、見ていない版は上書きしない', () async {
      final (a, b) = await twoDevices();
      await b.edit(2000);
      await b.syncOnce();
      await a.edit(3000);
      final shown = await a.check();
      await b.edit(2100);
      await b.syncOnce();
      final r = await a.push(over: shown);
      expect((r.state, _balanceIn(r.remote!)), (DriveSyncState.conflict, 2100));
      expect(_balanceIn(drive.remote!), 2100);
      expect((await a.push(over: r)).state, DriveSyncState.upToDate); // 見たうえで選べば書く
      expect(_balanceIn(drive.remote!), 3000);
    });

    test('競合のまま確認を繰り返しても、中身は 1 回しか読まない', () async {
      final (a, b) = await twoDevices();
      await b.edit(2000);
      await b.syncOnce();
      await a.edit(3000);
      final reads = drive.reads;
      for (var i = 0; i < 3; i++) {
        expect((await a.check()).state, DriveSyncState.conflict);
      }
      expect(drive.reads - reads, 1);
    });

    test('設定の「この端末の内容で上書きする」は、競合していても・中身が壊れていても書く', () async {
      final (a, b) = await twoDevices();
      await b.edit(2000);
      await b.syncOnce();
      await a.edit(3000);
      expect((await a.push(force: true)).state, DriveSyncState.upToDate);
      expect(await b.syncOnce(), DriveSyncState.upToDate); // B の変更も見たことにして書いている
      expect(b.balance, 3000);
      drive.remote = DriveSnapshot(updatedAt: _now, device: '?', json: 'null');
      expect((await a.check()).state, DriveSyncState.remoteNewer);
      expect((await a.syncOnce()), DriveSyncState.error);
      expect(a.balance, 3000);
      expect((await a.push(force: true)).state, DriveSyncState.upToDate);
      expect(_balanceIn(drive.remote!), 3000);
    });
  });

  group('同時に書いた（書く直前の確認をすり抜けた）', () {
    /// A が書く直前に、B の 2,000 円が入った（B の版は、A の版の 1 つ前に残る）
    Future<(Device, Device, DriveSyncResult)> raced({void Function()? before}) async {
      final (a, b) = await twoDevices();
      await b.edit(1050); // A は、B の前の保存は見ている
      await b.syncOnce();
      await a.syncOnce();
      await a.edit(1100);
      await b.edit(2000);
      drive.beforeWrite = () async {
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        a.use();
      };
      before?.call();
      return (a, b, await a.push());
    }

    test('書いた直後に気づき、選ぶまで B の版を消えないようにする。どちらを選んでも両方の端末でそろう', () async {
      for (final keepLocal in [true, false]) {
        drive.files.clear();
        final (a, b, r) = await raced();
        expect((r.state, _balanceIn(r.remote!), _balanceIn(drive.remote!)), (DriveSyncState.conflict, 2000, 1100));
        expect(drive.kept, {r.remote!.head!.revision});
        await a.boot(); // 再起動しても忘れない
        expect((await a.check()).state, DriveSyncState.conflict);
        expect((await b.check()).state, DriveSyncState.conflict, reason: 'B も、自分の保存を見ていない版だと分かる');
        await a.syncOnce(keepLocal: (_) => keepLocal);
        expect(drive.kept, isEmpty);
        // 💡 B の版を選んだときは、すぐにそれをドライブの最新にする（「最新です」と言いながら、ドライブには別の中身が残っていた）
        expect(_balanceIn(drive.remote!), a.balance);
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        final want = keepLocal ? 1100 : 2000;
        expect((a.balance, b.balance, _balanceIn(drive.remote!)), (want, want, want));
        expect([(await a.check()).state, (await b.check()).state], [DriveSyncState.upToDate, DriveSyncState.upToDate]);
      }
    });

    test('B の側で先に選んでも、A はもう聞かない', () async {
      final (a, b, _) = await raced();
      await b.syncOnce(keepLocal: (_) => true);
      expect(await a.syncOnce(), DriveSyncState.upToDate);
      expect((a.balance, b.balance), (2000, 2000));
      expect((await a.check()).state, DriveSyncState.upToDate);
      expect(drive.kept, isEmpty, reason: '選び終わったら、残しておく印を外す');
      expect((await a.check()).state, DriveSyncState.upToDate);
    });

    test('版の一覧を取れなければ「最新」と言わず、取れるようになったら気づく', () async {
      final (a, _, r) = await raced(before: () => drive.noRevisionList = true);
      expect((r.state, r.unverified), (DriveSyncState.upToDate, true));
      expect(r.message, isNot(contains('最新')));
      final again = await a.check();
      expect((again.state, again.unverified), (DriveSyncState.upToDate, true));
      drive.noRevisionList = false;
      await a.boot();
      expect((await a.check()).state, DriveSyncState.conflict);
    });

    test('上書きした版を「残す」にできなくても、同期は止めず「最新」とも言わない。できるようになったら気づく', () async {
      final (a, _, r) = await raced(before: () => drive.keepFails = true);
      expect((r.state, r.unverified), (DriveSyncState.upToDate, true));
      await a.edit(1200);
      expect((await a.push()).state, DriveSyncState.upToDate);
      expect(_balanceIn(drive.remote!), 1200);
      drive.keepFails = false;
      final again = await a.check();
      expect((again.state, _balanceIn(again.remote!)), (DriveSyncState.conflict, 2000));
    });

    test('確認が済まないうちに何度保存しても、いちばん新しい「上書きした版」に気づく。結果を受け取れなくても同じ', () async {
      final (a, _, _) = await raced(before: () => drive.noRevisionList = true);
      for (final v in [1200, 1300]) {
        await a.edit(v);
        expect((await a.push()).unverified, true);
      }
      await a.edit(1400);
      drive.loseResponses = true;
      await a.push();
      drive.loseResponses = false;
      await a.boot();
      drive.noRevisionList = false;
      final r = await a.check();
      expect((r.state, _balanceIn(r.remote!)), (DriveSyncState.conflict, 2000));
      expect(drive.kept, {r.remote!.head!.revision});
      await a.syncOnce(keepLocal: (_) => true);
      expect(((await a.check()).state, _balanceIn(drive.remote!), drive.kept.length), (DriveSyncState.upToDate, 1400, 0));
    });

    test('重なっていなければ、確認は 1 回で終わる', () async {
      final (a, _) = await twoDevices();
      await a.edit(1100);
      final r = await a.push();
      expect((r.unverified, a.s.driveSyncRecord.base.unverifiedAfter), (false, null));
    });

    test('上書きした版がもう残っていなければ、選べないので最新に戻る', () async {
      final (a, _, r) = await raced();
      drive.files.single.revisions.removeWhere((x) => x.head!.revision == r.remote!.head!.revision);
      await a.boot();
      expect((await a.check()).state, DriveSyncState.upToDate);
    });
  });

  // 💡 判定は通信を待つので、その間に状況が変わる。送る直前に確かめ直す（6b の独立レビューの指摘）
  group('送るまでの間に、送ってはいけなくなった', () {
    test('この端末に保存できていない変更は送らない（開き直すと変更は消えているので、古い中身でドライブを上書きしてしまう）', () async {
      final (a, b) = await twoDevices();
      a.browser.storage.failing.add('saved_pending_write');
      await a.edit(1100);
      expect(a.s.store.storageIssue, StorageIssue.saveFailed);
      final r = await a.push();
      expect((r.state, _balanceIn(drive.remote!)), (DriveSyncState.error, 1000));
      expect(r.error, contains('保存できていない変更'));
      expect((await a.push(force: true)).state, DriveSyncState.error);
      a.browser.storage.failing.clear();
      await a.boot();
      expect((a.balance, (await a.check()).state), (1000, DriveSyncState.upToDate));
      await b.edit(1200);
      await b.syncOnce();
      await a.syncOnce();
      expect(a.balance, 1200);
    });

    test('保存の途中で失敗しても同じ（送る前に、保存が終わるのを待つ）', () async {
      final (a, _) = await twoDevices();
      a.use();
      a.browser.storage.failing.add('saved_pending_write');
      a.s.balanceRepository.updateBalance(1100); // 保存はまだ終わっていない
      expect((await a.push()).state, DriveSyncState.error);
      expect(_balanceIn(drive.remote!), 1000);
    });

    test('止まっていたタブが、別のタブの保存の後で動き出しても、古い中身・古い記録を書かない', () async {
      for (final freezeAt in ['判定の後', '書いている途中']) {
        drive.files.clear();
        final (a, b) = await twoDevices();
        await a.edit(2000);
        late HouseholdSession tab2;
        final sync2 = DriveSync.withStore(drive);
        Future<void> otherTab() async {
          tab2 = await a.browser.open(() => _now);
          tab2.balanceRepository.updateBalance(3000);
          await tab2.store.drain();
          expect((await sync2.pushNow(tab2)).state, DriveSyncState.upToDate);
        }

        freezeAt == '判定の後' ? drive.afterHeads = otherTab : drive.beforeWrite = otherTab;
        final r = await a.push();
        expect((r.state, r.error), (DriveSyncState.error, HouseholdSession.kOtherTabMessage), reason: freezeAt);
        // 書いている途中だったなら、古い中身が後から届いている。黙って取り込まない
        final c = await sync2.check(tab2);
        if (freezeAt == '判定の後') {
          expect(c.state, DriveSyncState.upToDate);
        } else {
          expect((c.state, _balanceIn(c.remote!)), (DriveSyncState.conflict, 2000));
          await sync2.pushNow(tab2, over: c);
        }
        expect((tab2.store.state.currentBalance, _balanceIn(drive.remote!)), (3000, 3000), reason: freezeAt);
        expect(await b.syncOnce(), DriveSyncState.upToDate);
        expect(b.balance, 3000);
      }
    });

    test('判定の間に始まった復元の途中の中身は送らない', () async {
      final (a, _) = await twoDevices();
      final backup = jsonEncode((jsonDecode(a.s.exportJson()) as Map)..['currentBalance'] = 7);
      await a.edit(1100);
      late Future<Object?> restoring;
      drive.afterHeads = () async {
        a.browser.storage.failing.add('saved_planned_incomes');
        restoring = a.s.importJson(backup).then<Object?>((_) => null, onError: (Object e) => e);
      };
      await a.push();
      expect(await restoring, isNotNull, reason: '復元は失敗して、元の中身に戻る');
      expect(a.balance, 1100);
      expect(_balanceIn(drive.remote!), isNot(7));
    });

    test('「ドライブを残す」を選ぶまでの間に変わっていたら、捨てずに選び直してもらう', () async {
      final (a, b) = await twoDevices();
      await b.edit(2000);
      await b.syncOnce();
      await a.edit(3000);
      final shown = await a.check();
      await a.edit(3500);
      expect((await a.pull(chosen: shown)).state, DriveSyncState.localChangedSinceCheck);
      expect(a.balance, 3500);
    });
  });

  group('書けたが、結果を受け取れなかった', () {
    Future<(Device, Device)> lost() async {
      final (a, b) = await twoDevices();
      await a.edit(1100);
      drive.loseResponses = true;
      expect((await a.push()).state, DriveSyncState.error);
      drive.loseResponses = false;
      expect(_balanceIn(drive.remote!), 1100);
      return (a, b);
    }

    test('次の確認で自分の保存だと分かる（競合にしない・もう一度書かない）。再起動しても同じ', () async {
      for (final reboot in [false, true]) {
        drive.files.clear();
        final (a, _) = await lost();
        if (reboot) await a.boot();
        final writes = drive.writes;
        expect(await a.syncOnce(), DriveSyncState.upToDate);
        expect(drive.writes, writes);
      }
    });

    test('その後にこの端末で変えていたら、変えた分だけを次の保存で送る', () async {
      final (a, b) = await lost();
      await a.edit(1200);
      expect((await a.check()).state, DriveSyncState.localNewer);
      await a.syncOnce();
      await b.syncOnce();
      expect(b.balance, 1200);
    });

    test('別の端末がそれを見て書いていたら、変えていなければ取り込む・変えていれば競合', () async {
      for (final edited in [false, true]) {
        drive.files.clear();
        final (a, b) = await lost();
        await b.syncOnce();
        await b.edit(2000);
        await b.syncOnce();
        if (edited) await a.edit(1200);
        expect((await a.check()).state, edited ? DriveSyncState.conflict : DriveSyncState.remoteNewer);
      }
    });

    test('そのとき別の端末と重なっていても気づく', () async {
      final (a, b) = await twoDevices();
      await a.edit(1100);
      await b.edit(2000);
      drive.beforeWrite = () async {
        await b.syncOnce();
        drive.loseResponses = true;
        a.use();
      };
      expect((await a.push()).state, DriveSyncState.error);
      drive.loseResponses = false;
      final r = await a.check();
      expect((r.state, _balanceIn(r.remote!)), (DriveSyncState.conflict, 2000));
    });

    test('遅れて届いた自分の保存が、次の保存の直前に挟まっても、別の端末の変更とは取り違えない', () async {
      final (a, _) = await twoDevices();
      await a.edit(1100);
      final json = a.s.exportJson();
      drive.beforeWrite = () async => throw Exception('timeout');
      await a.push();
      final late = a.s.driveSyncRecord.base;
      await a.edit(1200);
      drive.beforeWrite = () async => drive.put(DriveSnapshot(
            updatedAt: _now,
            device: 'A',
            json: json,
            lineage: DriveLineage(writer: late.writer, seq: late.sending!.seq, seen: {late.writer: late.sending!.seq}).toJson(),
          ));
      final r = await a.push();
      expect((r.state, r.unverified, _balanceIn(drive.remote!)), (DriveSyncState.upToDate, false, 1200));
      expect(drive.kept, isEmpty);
    });

    test('送れていなければ（届いていない）、もう一度送る', () async {
      final (a, b) = await twoDevices();
      await a.edit(1100);
      drive.beforeWrite = () async => throw Exception('Failed to fetch');
      expect((await a.push()).state, DriveSyncState.error);
      expect(await a.syncOnce(), DriveSyncState.upToDate);
      await b.syncOnce();
      expect(b.balance, 1100);
    });
  });

  group('2 台が同時に最初のファイルを作った', () {
    test('同じ名前のファイルが 2 つできても、どちらの中身も見せて選んでもらい、そろう', () async {
      for (final keepLocal in [true, false]) {
        drive.files.clear();
        final a = await device('A');
        final b = await device('B');
        await a.edit(1000);
        await b.edit(2000);
        drive.beforeWrite = () async {
          await b.syncOnce();
          a.use();
        };
        await a.push();
        expect(drive.files, hasLength(2));
        final r = await a.check();
        expect((r.state, _balanceIn(r.remote!)), (DriveSyncState.conflict, 2000)); // 正本は先にできた B のファイル
        final rb = await b.check();
        expect((rb.state, _balanceIn(rb.remote!)), (DriveSyncState.conflict, 1000)); // もう 1 つのファイル
        await a.syncOnce(keepLocal: (_) => keepLocal);
        for (final d in [b, a, b, a]) {
          await d.syncOnce();
        }
        final want = keepLocal ? 1000 : 2000;
        expect((a.balance, _balanceIn(drive.remote!)), (want, want));
        // B がまだ A のファイルを見ていなければ、もう 1 回だけ選ぶことがある（黙って捨てない）
        if ((await b.check()).state == DriveSyncState.conflict) await b.syncOnce(keepLocal: (_) => true);
        for (final d in [a, b, a, b]) {
          await d.syncOnce();
        }
        expect((a.balance, b.balance), (want, want));
        expect([(await a.check()).state, (await b.check()).state], [DriveSyncState.upToDate, DriveSyncState.upToDate]);
        expect(drive.files, hasLength(2), reason: '自動では消さない');
      }
    });
  });

  test('以前の版のアプリが作った 2 つ目のファイル（系譜が無い）も、一度選べば、変わるまでもう聞かない', () async {
    final (a, _) = await twoDevices();
    DriveSnapshot second(int balance) => DriveSnapshot(
        updatedAt: _now, device: '以前の版', json: jsonEncode((jsonDecode(drive.remote!.json) as Map)..['currentBalance'] = balance));
    final other = drive.createAnother(second(5000));
    for (final keepLocal in [true, false]) {
      final r = await a.check();
      expect((r.state, _balanceIn(r.remote!)), (DriveSyncState.conflict, keepLocal ? 5000 : 6000));
      await a.syncOnce(keepLocal: (_) => keepLocal);
      await a.syncOnce();
      final reads = drive.reads;
      expect((await a.check()).state, DriveSyncState.upToDate);
      expect((drive.reads, a.balance, _balanceIn(drive.remote!)), (reads, keepLocal ? 1000 : 6000, keepLocal ? 1000 : 6000));
      if (keepLocal) drive.put(second(6000), fileId: other.fileId); // 以前の版がまた書いた
    }
  });

  group('以前の版のアプリ', () {
    test('書いた中身は取り込み、その版が捨てた項目は戻してドライブへ書き直す', () async {
      final (a, b) = await twoDevices();
      a.use();
      a.s.shiftRepository
        ..addWorkplace(Workplace(id: 'w1', name: 'カフェ'))
        ..retireWorkplace('w1', DateTime(2026, 11, 30));
      await a.s.store.drain();
      await a.syncOnce();
      await b.syncOnce();
      drive.put(_oldApp(drive.remote!, balance: 5000));
      final r = await a.check();
      expect(r.state, DriveSyncState.remoteNewer);
      await a.syncOnce();
      expect((a.balance, a.s.store.state.workplaces.single.retiredOn), (5000, DateTime(2026, 11, 30)));
      expect((jsonDecode(drive.remote!.json) as Map)['version'], kBackupVersion);
      await b.syncOnce();
      expect((b.balance, b.s.store.state.workplaces.single.retiredOn), (5000, DateTime(2026, 11, 30)));
      final writes = drive.writes;
      for (final d in [a, b, a, b]) {
        expect(await d.syncOnce(), DriveSyncState.upToDate);
      }
      expect(drive.writes, writes, reason: '書き合いにならない');
    });

    test('本人がファイルから復元したときは、ファイルの中身どおりにする（この端末の項目を戻さない）', () async {
      final (a, _) = await twoDevices();
      a.use();
      a.s.shiftRepository
        ..addWorkplace(Workplace(id: 'w1', name: 'カフェ'))
        ..retireWorkplace('w1', DateTime(2026, 11, 30));
      await a.s.store.drain();
      await a.syncOnce();
      final file = jsonDecode(_oldApp(drive.remote!).json) as Map<String, dynamic>;
      await a.s.importJson(jsonEncode(asOnlyVersion(1, jsonDecode(jsonEncode(file)) as Map<String, dynamic>)));
      expect(a.s.store.state.workplaces.single.retiredOn, isNull);
      // いまの版が書いたものを、以前の版が書き戻したファイルなら、そのファイルに入っている控えから戻す
      a.s.shiftRepository.retireWorkplace('w1', DateTime(2026, 11, 25));
      await a.s.importJson(jsonEncode(file));
      expect(a.s.store.state.workplaces.single.retiredOn, DateTime(2026, 11, 30));
    });

    test('この端末にも変更があれば競合', () async {
      final (a, _) = await twoDevices();
      drive.put(_oldApp(drive.remote!, balance: 5000));
      await a.edit(1100);
      expect((await a.check()).state, DriveSyncState.conflict);
    });

    /// 版の記録（saved_drive_base）が無い、以前の版の同期の記録だけの端末にする
    Future<void> forgetBase(Device d) async {
      d.browser.storage.data.remove('flutter.${DriveSyncRecord.kBase}');
      await d.boot();
    }

    test('同期の記録が時刻だけでも、変わっていなければ版を覚えるだけ（次からは中身を読まない）', () async {
      final (a, _) = await twoDevices();
      await forgetBase(a);
      expect((await a.check()).state, DriveSyncState.upToDate);
      final reads = drive.reads;
      expect((await a.check()).state, DriveSyncState.upToDate);
      expect(drive.reads, reads);
    });

    test('同期の記録が時刻だけのときの、この端末の変更・向こうの変更（時計の遅れた端末の変更も）', () async {
      final (a, b) = await twoDevices(offsetB: const Duration(minutes: -5));
      await a.edit(1100);
      await forgetBase(a);
      expect((await a.check()).state, DriveSyncState.localNewer);
      await a.boot(); // 版を覚えた後に再起動しても、まだ送っていないことを忘れない
      expect((await a.check()).state, DriveSyncState.localNewer);
      await a.syncOnce();
      await b.syncOnce();
      await b.edit(2000);
      await b.syncOnce();
      await forgetBase(a);
      expect((await a.check()).state, DriveSyncState.remoteNewer);
      await a.edit(1200);
      expect((await a.check()).state, DriveSyncState.conflict);
    });

    test('時計の遅れた端末の保存にも、以前の版の端末が気づく（更新時刻は、前に見た版より必ず後にする）', () async {
      final (a, _) = await twoDevices();
      final late_ = await device('遅れた端末', offset: const Duration(minutes: -5));
      await late_.syncOnce();
      final old = OldDevice(drive)..syncOnce(keepLocal: (_) => fail('変えていない'));
      old.edit(5000);
      old.syncOnce(keepLocal: (_) => fail('向こうは変わっていない'));
      await late_.syncOnce();
      await late_.edit(6000);
      await late_.syncOnce();
      old.syncOnce(keepLocal: (_) => fail('変えていない'));
      expect(old.balance, 6000);
      // 競合で「この端末を残す」を選んだときも同じ
      old.edit(7000);
      old.syncOnce(keepLocal: (_) => fail('向こうは変わっていない'));
      await late_.edit(8000);
      await late_.syncOnce(keepLocal: (_) => true);
      old.syncOnce(keepLocal: (_) => fail('変えていない'));
      expect(old.balance, 8000);
      await a.syncOnce();
      expect(a.balance, 8000);
    });

    test('以前の版が間に書いて系譜が途切れても、変えていない端末には聞かない', () async {
      final (a, b) = await twoDevices();
      await b.edit(1500);
      await b.syncOnce();
      drive.put(_oldApp(drive.remote!, balance: 5000));
      await a.syncOnce();
      await b.syncOnce();
      for (final v in [5100, 5200]) {
        await a.edit(v);
        await a.syncOnce();
      }
      expect(await b.syncOnce(), DriveSyncState.upToDate);
      expect(b.balance, 5200);
      // 以前の版の中身と競合して「この端末を残す」を選んだ後も同じ
      drive.put(_oldApp(drive.remote!, balance: 6000));
      await b.syncOnce();
      await a.edit(6100);
      expect(await a.syncOnce(keepLocal: (_) => true), DriveSyncState.upToDate);
      expect(await b.syncOnce(), DriveSyncState.upToDate);
      expect(b.balance, 6100);
    });

    test('新しい版のアプリが書いた中身は、取り込まず・上書きもしない', () async {
      final (a, _) = await twoDevices();
      final m = jsonDecode(drive.remote!.json) as Map<String, dynamic>..['version'] = kBackupVersion + 1;
      drive.put(DriveSnapshot(updatedAt: _now, device: '新しい版', json: jsonEncode(m)));
      expect((await a.check()).state, DriveSyncState.error);
      await a.edit(1100);
      expect((await a.push()).state, DriveSyncState.error);
      expect((jsonDecode(drive.remote!.json) as Map)['version'], kBackupVersion + 1);
    });
  });

  // 💡 公開中の版と混ざって使っている間。以前の版は、見ていない版を確かめずに上書きするので、割り込みは起こさない
  group('以前の版の端末が混ざっていても、選んでいない変更が黙って消えない', () {
    for (var seed = 0; seed < 6; seed++) {
      test('乱数 $seed', () async {
        final random = Random(seed);
        final devices = [await device('A', offset: const Duration(minutes: -7)), await device('B', offset: const Duration(minutes: 2))];
        await devices.first.edit(0);
        await devices.first.syncOnce();
        final old = OldDevice(drive);
        final parent = <int, int>{};
        final discarded = <int>{0};
        var next = 1;
        bool choose(int local, DriveSnapshot remote) {
          final keepLocal = random.nextBool();
          discarded.add(keepLocal ? _balanceIn(remote) : local);
          return keepLocal;
        }

        Future<DriveSyncState> sync(Device d) => d.syncOnce(keepLocal: (r) => choose(d.balance, r.remote!));
        void syncOld() => old.syncOnce(keepLocal: (r) => choose(old.balance, r));
        syncOld();
        for (var step = 0; step < 60; step++) {
          _now = _now.add(Duration(seconds: random.nextInt(40)));
          final d = devices[random.nextInt(2)];
          switch (random.nextInt(8)) {
            case < 2:
              parent[next] = d.balance;
              await d.edit(next++);
            case 2:
              parent[next] = old.balance;
              old.edit(next++);
            case 3:
              await d.boot();
            case < 6:
              await sync(d);
            default:
              syncOld();
          }
        }
        for (var i = 0; i < 4; i++) {
          syncOld();
          for (final d in devices) {
            await sync(d);
          }
        }
        expect((devices[0].balance, devices[1].balance), (old.balance, old.balance));
        final known = <int>{};
        for (final start in {...discarded, old.balance}) {
          for (int? v = start; v != null && known.add(v); v = parent[v]) {}
        }
        expect([for (final v in parent.keys) if (!known.contains(v)) v], isEmpty, reason: '選んでいないのに消えた変更');
      });
    }
  });

  // 💡 3 台がばらばらに編集・同期・再起動し、割り込みと電波の切れも起きる。残高に 1 つずつ違う数を入れて、変更の行方を追う:
  //   どの変更も、最後の中身の元になっているか、本人が競合で「残さない」と選んだものの元になっているか、のどちらか
  group('ばらばらの順番でも、選んでいない変更が黙って消えない', () {
    for (var seed = 0; seed < 8; seed++) {
      test('乱数 $seed', () async {
        final random = Random(seed);
        final devices = [
          await device('A'),
          await device('B', offset: const Duration(minutes: -7)),
          await device('C', offset: const Duration(hours: 3)),
        ];
        final parent = <int, int>{}; // 変更 → その元の中身
        final discarded = <int>{0};
        var next = 1;
        bool choose(Device d, DriveSyncResult r) {
          final keepLocal = random.nextBool();
          discarded.add(keepLocal ? _balanceIn(r.remote!) : d.balance);
          return keepLocal;
        }

        Future<void> edit(Device d) async {
          parent[next] = d.balance;
          await d.edit(next++);
        }

        for (var step = 0; step < 60; step++) {
          _now = _now.add(Duration(seconds: random.nextInt(40)));
          final d = devices[random.nextInt(3)];
          switch (random.nextInt(10)) {
            case < 4:
              await edit(d);
            case 4:
              await d.boot();
            case 5: // 書く直前に別の端末が割り込む（結果も受け取れないことがある）
              final other = devices[(devices.indexOf(d) + 1) % 3];
              final lose = random.nextBool();
              await edit(d);
              drive.beforeWrite = () async {
                await edit(other);
                await other.syncOnce(keepLocal: (r) => choose(other, r));
                drive.loseResponses = lose;
                d.use();
              };
              await d.syncOnce(keepLocal: (r) => choose(d, r));
              drive
                ..loseResponses = false
                ..beforeWrite = null;
            case 6: // 競合をあとで選ぶ
              await d.syncOnce();
            default:
              await d.syncOnce(keepLocal: (r) => choose(d, r));
          }
        }
        // 全部の端末を、そろうまで同期する
        var rounds = 0;
        while (true) {
          final writes = drive.writes;
          final states = [for (final d in devices) await d.syncOnce(keepLocal: (r) => choose(d, r))];
          if (states.every((s) => s == DriveSyncState.upToDate) && drive.writes == writes && {for (final d in devices) d.balance}.length == 1) break;
          expect(++rounds, lessThan(15), reason: '同期が終わらない');
        }
        final known = <int>{};
        for (final start in {...discarded, devices.first.balance}) {
          for (int? v = start; v != null && known.add(v); v = parent[v]) {}
        }
        expect([for (final v in parent.keys) if (!known.contains(v)) v], isEmpty, reason: '選んでいないのに消えた変更');
        expect(_balanceIn(drive.remote!), devices.first.balance);
      });
    }
  });
}
