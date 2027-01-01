// 💡 Gmail の取得で、変わっていなければ何も変えない・保存しない（Phase 6c。docs/phase6-risks.md P2）。
//   5 分ごとの取得が「この端末での変更」になると、2 台で開いているだけで毎回競合になり、選ばなかった端末の入力が消える
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

final _day = DateTime(2026, 12, 10, 9);

MailPayment _mail(String id, int amount, DateTime date,
        {String card = 'A', PaymentSource source = PaymentSource.usage, String note = ''}) =>
    (cardName: card, amount: amount, date: date, note: note, source: source, sourceId: id);

String _contents(HouseholdHarness a) => jsonEncode(HouseholdCodec.toStorage(a.session.store.state));

void main() {
  late DateTime now;
  late HouseholdHarness app;
  setUp(() async {
    now = _day;
    app = await clockApp(() => now);
  });

  ({int added, int removed}) sync(List<MailPayment> mails, {DateTime? since, Map<String, DateTime>? received}) {
    now = now.add(const Duration(minutes: 5));
    return app.cardRepository.reconcilePayments(mails, since: since ?? DateTime(2026, 11), mailReceivedAt: received);
  }

  List<(String, String, int)> rows() => [for (final p in app.payments) (p.id, p.sourceId, p.amount)];

  final mails = [
    _mail('m3', 300, DateTime(2026, 12, 9, 12), note: '店C'),
    _mail('m2', 200, DateTime(2026, 12, 8, 12)),
    _mail('m1#0', 100, DateTime(2026, 12, 7, 12)),
    _mail('m1#1', 150, DateTime(2026, 12, 7, 13)),
  ];

  test('新しいメールが先頭に入っても、前からある明細の ID と並び順は変わらない', () {
    sync(mails);
    app.cardRepository.addPayment(cardName: 'A', amount: 999, date: DateTime(2026, 12, 1));
    final before = rows();
    expect(before.map((r) => r.$1).toSet(), hasLength(5));
    expect(sync([_mail('m4', 400, DateTime(2026, 12, 10, 8)), ...mails]), (added: 1, removed: 0));
    expect(rows().take(5), before);
    expect(rows().last.$2, 'm4');
    expect(sync([_mail('m4', 400, DateTime(2026, 12, 10, 8)), ...mails.reversed]), (added: 0, removed: 0));
    expect(rows().take(5), before, reason: 'メールの並びが違っても同じ');
  });

  test('変わっていなければ、変更時刻・リビジョン・端末の保存のどれも進まない', () async {
    sync(mails);
    await app.session.store.drain();
    final (at, revision, contents) = (app.dataUpdatedAt, app.session.store.revision, _contents(app));
    var notified = 0;
    app.session.store.addRevisionListener(() => notified++);
    for (var i = 0; i < 3; i++) {
      expect(sync(mails), (added: 0, removed: 0));
    }
    expect((app.dataUpdatedAt, app.session.store.revision, _contents(app), notified), (at, revision, contents, 0));
  });

  test('金額・日付が直ったメールは、同じ ID のまま中身だけ変わる（1 円の違いも保存する）', () {
    sync(mails);
    final before = rows();
    final revision = app.session.store.revision;
    expect(sync([_mail('m3', 301, DateTime(2026, 12, 9, 12), note: '店C'), ...mails.skip(1)]), (added: 1, removed: 1));
    expect(app.payments.first.amount, 301);
    expect(rows().map((r) => r.$1), before.map((r) => r.$1));
    expect(app.session.store.revision, revision + 1);
  });

  test('消えたメールの明細だけが消える', () {
    sync(mails);
    final before = rows();
    sync(mails.where((m) => m.sourceId != 'm2').toList());
    expect(rows(), [for (final r in before) if (r.$2 != 'm2') r]);
  });

  test('同じ内容のメールがもう 1 通届いても、前の明細のまま（手書きのメモも外れない）', () async {
    sync(mails);
    final id = app.payments.firstWhere((p) => p.sourceId == 'm2').id;
    app.cardRepository.setPaymentNote(id, '家賃の一部');
    final before = _contents(app);
    final revision = app.session.store.revision;
    expect(sync([_mail('m9', 200, DateTime(2026, 12, 8, 12)), ...mails]), (added: 0, removed: 0));
    expect((_contents(app), app.session.store.revision), (before, revision));
    // 前のメールが取れなくなったら、もう 1 通の方に替わる（同じ明細として ID は引き継ぐ）
    sync([_mail('m9', 200, DateTime(2026, 12, 8, 12)), ...mails.where((m) => m.sourceId != 'm2')]);
    expect(app.payments.firstWhere((p) => p.id == id).sourceId, 'm9');
  });

  test('手で入れた明細が正式の明細に置き換わる・銀行の確定で請求予定が消える、の後も落ち着く', () {
    app.cardRepository.addPayment(cardName: 'A', amount: 200, date: DateTime(2026, 12, 8));
    sync(mails);
    expect(app.payments.where((p) => p.source == PaymentSource.manual), isEmpty);
    final bill = _mail('b1', 5000, DateTime(2026, 12, 27), source: PaymentSource.billing);
    sync([...mails, bill]);
    final all = [...mails, bill, _mail('k1', 5100, DateTime(2026, 12, 28), source: PaymentSource.bank)];
    sync(all);
    expect(app.payments.map((p) => p.sourceId), isNot(contains('b1')));
    final (before, revision) = (_contents(app), app.session.store.revision);
    sync(all);
    expect((_contents(app), app.session.store.revision), (before, revision));
  });

  // 💡 ID を引き継ぐ前と、金額・カード・件数は同じでなければならない。前の明細が無いところから作った結果と比べる
  test('乱数: 何度取り込んでも ID は重ならず、最後のメールだけで作ったのと同じ明細になる。もう一度取り込んでも変わらない', () async {
    for (var seed = 0; seed < 30; seed++) {
      final random = Random(seed);
      app = await clockApp(() => now);
      List<MailPayment> make() => [
            for (var i = 0; i < 14; i++)
              if (random.nextInt(4) > 0)
                _mail(
                  random.nextInt(9) == 0 ? '' : 'm${random.nextInt(8)}#$i',
                  (random.nextInt(4) + 1) * 1000,
                  DateTime(2026, 11 + random.nextInt(2), random.nextInt(4) + 5),
                  card: ['A', 'B'][random.nextInt(2)],
                  source: [PaymentSource.usage, PaymentSource.billing, PaymentSource.bank][random.nextInt(3)],
                ),
          ]..shuffle(random);
      late List<MailPayment> last;
      for (var i = 0; i < 4; i++) {
        last = make();
        sync(last, since: DateTime(2026, 1));
        final ids = app.payments.map((p) => p.id).toList();
        expect(ids.toSet(), hasLength(ids.length), reason: 'seed $seed: ID の重なり');
      }
      List<String> keys() => [for (final p in app.payments) '${p.cardName}|${p.amount}|${p.paymentDate}|${p.source}']..sort();
      final got = keys();
      expect(got, isNotEmpty);
      final (contents, revision) = (_contents(app), app.session.store.revision);
      sync(last, since: DateTime(2026, 1));
      expect((_contents(app), app.session.store.revision), (contents, revision), reason: 'seed $seed: もう一度');
      app = await clockApp(() => now);
      sync(last, since: DateTime(2026, 1));
      expect(keys(), got, reason: 'seed $seed');
    }
  });

  test('skipIfSame: 中身が同じなら何もしない。変更時刻のほかに違いがあれば保存する', () {
    final HouseholdStore store = app.session.store;
    final (at, revision) = (store.state.dataUpdatedAt, store.revision);
    store.transact('同じ', (tx) => tx.data.currentBalance = tx.data.currentBalance, skipIfSame: true);
    expect((store.state.dataUpdatedAt, store.revision), (at, revision));
    store.transact('違う', (tx) => tx.data.currentBalance += 1, skipIfSame: true);
    expect(store.revision, revision + 1);
    expect(store.state.dataUpdatedAt, isNot(at));
  });
}
