// 「見込みが変わった理由」で比べる前回の記録（lib/app/forecast_baseline.dart）を、いつ取り直すか。
//   設計 §13 Q2: 本人が「確認した」を押したとき・初めて・復元したときだけ。ドライブの自動の同期では消さない
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/forecast_baseline.dart';
import 'package:my_counter_app/app/household_session.dart';
import 'package:my_counter_app/domain/forecast/forecast_change.dart';

import '../support/fake_browser.dart';

const _key = ForecastBaseline.kKey;

void main() {
  late DateTime now;
  DateTime clock() => now;
  setUp(() => now = DateTime(2026, 11, 10, 10));

  final nov = DateTime(2026, 11);
  ForecastRecord? stored(FakeBrowser b) =>
      b.storage[_key] == null ? null : ForecastRecord.tryParse(jsonDecode(b.storage[_key]! as String));
  int? remembered(HouseholdSession s) => s.forecastBaseline.record?.endOf(nov);

  Future<HouseholdSession> openWith(FakeBrowser b, int balance) async {
    final s = await b.open(clock);
    s.balanceRepository.updateBalance(balance);
    await s.store.drain();
    await pumpEventQueue();
    return s;
  }

  test('残高を入力するまでは取らない。初めて入力したときの見込みを取り、開き直しても同じ記録と比べる', () async {
    final b = FakeBrowser();
    final s = await b.open(clock);
    expect((s.forecastBaseline.record, b.storage[_key]), (null, null));
    s.balanceRepository.updateBalance(50000);
    await s.store.drain();
    await pumpEventQueue();
    expect((remembered(s), stored(b)!.endOf(nov)), (50000, 50000));

    s.balanceRepository.updateBalance(40000); // 変えても、記録はそのまま
    await s.store.drain();
    now = DateTime(2026, 11, 20);
    expect(remembered(await b.open(clock)), 50000);
  });

  test('「確認した」で、見ていた見込みを記録にする（押すまでに変わった分は、次に出る）', () async {
    final b = FakeBrowser();
    final s = await openWith(b, 50000);
    s.balanceRepository.updateBalance(40000);
    final seen = s.calc.forecast.record();
    s.balanceRepository.updateBalance(30000);
    await s.forecastBaseline.confirm(seen);
    expect((remembered(s), stored(b)!.endOf(nov)), (40000, 40000));
    await s.store.drain(); // 書き終えてから次のテストへ（端末の保存は 1 つを差し替えて使う）
  });

  test('書けなければ「確認した」にしない', () async {
    final b = FakeBrowser();
    final s = await openWith(b, 50000);
    s.balanceRepository.updateBalance(40000);
    b.storage.failing.add(_key);
    await expectLater(s.forecastBaseline.confirm(s.calc.forecast.record()), throwsA(anything));
    expect((remembered(s), stored(b)!.endOf(nov)), (50000, 50000));
  });

  test('復元したら取り直す。ドライブの取り込みでは取り直さない', () async {
    final other = await openWith(FakeBrowser(), 7000);
    final text = other.exportJson();

    final b = FakeBrowser();
    final s = await openWith(b, 50000);
    await s.runWithDataLock('ドライブ', (lock) => s.importFromDrive(text, lock: lock));
    await pumpEventQueue();
    expect((s.store.state.currentBalance, remembered(s), stored(b)!.endOf(nov)), (7000, 50000, 50000));

    s.balanceRepository.updateBalance(9000);
    await s.importJson(text);
    await pumpEventQueue();
    expect((s.store.state.currentBalance, remembered(s), stored(b)!.endOf(nov)), (7000, 7000, 7000));
  });

  test('失敗した復元では取り直さない', () async {
    final text = (await openWith(FakeBrowser(), 7000)).exportJson();
    final b = FakeBrowser();
    final s = await openWith(b, 50000);
    s.balanceRepository.updateBalance(40000);
    await s.store.drain();
    b.storage.failing.add('saved_pending_write');
    await expectLater(s.importJson(text), throwsA(anything));
    b.storage.failing.clear();
    await pumpEventQueue();
    expect((s.store.state.currentBalance, remembered(s)), (40000, 50000));
  });

  test('読めない記録・もう比べられる月が無い古い記録は、取り直す', () async {
    for (final broken in ['', '{', '{"format":1}', '3']) {
      final b = FakeBrowser();
      await openWith(b, 50000);
      b.storage.data['flutter.$_key'] = broken;
      expect(remembered(await b.open(clock)), 50000, reason: broken);
    }
    final b = FakeBrowser();
    await openWith(b, 50000); // 11・12・1 月
    now = DateTime(2027, 1, 31);
    expect((await b.open(clock)).forecastBaseline.record!.firstMonth, nov);
    now = DateTime(2027, 2, 1);
    expect((await b.open(clock)).forecastBaseline.record!.firstMonth, DateTime(2027, 2));
  });

  test('書き出しに入らない', () async {
    final s = await openWith(FakeBrowser(), 50000);
    expect(s.exportJson(), isNot(contains('baseline')));
  });
}
