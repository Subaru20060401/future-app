// 💡 カードと明細の Repository（Phase 4-6c）を AppState を通さずに試す。
//   カード名の変更の全部の行き先は test/card_alias_test.dart、Amazon の付け替えは amazon_payment_test.dart、
//   画像の保存の失敗（再起動を含む）は card_icon_test.dart が AppState を通して確かめている。ここは取引の決まりを見る:
//   ・取り込み中はどの変更も始める前に断り、何も変えない
//   ・保存するかどうかは以前と同じ（無い ID の削除・戻す・メモ・付け替えは保存しない）
//   ・ゴミ箱と墓石（作り直しで復活させない）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/repositories/card_repository_local.dart';
import 'package:my_counter_app/data/stores/household_store.dart';
import 'package:my_counter_app/domain/gmail/reconcile.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/failing_prefs.dart';

final now = DateTime(2026, 12, 18, 10);

void main() {
  late CountingPrefsStore prefs;
  late HouseholdStore store;
  late CardRepositoryLocal repo;
  var n = 0;
  setUp(() async {
    prefs = await useCountingStore({});
    store = HouseholdStore(clock: () => now, onChanged: () {})..markLoaded();
    repo = CardRepositoryLocal(store, () => 'id${n++}');
  });

  Payment mail(String id, String card, int amount, {String sourceId = ''}) => Payment(
      id: id, cardName: card, amount: amount, paymentDate: DateTime(2026, 12, 3, 12), source: PaymentSource.usage, sourceId: sourceId);

  test('明細を足す: ID を振り、メモの前後の空白を落とす', () {
    repo.addPayment(cardName: 'A', amount: 1200, date: DateTime(2026, 12, 3), note: '  昼ごはん ');
    final p = store.state.payments.single;
    expect(p.id, startsWith('id'));
    expect(p.note, '昼ごはん');
    expect(store.revision, 1);
  });

  test('削除はゴミ箱へ移して墓石を残す。戻すと墓石も外す。完全に消しても墓石は残す', () {
    final p = mail('p1', 'A', 500, sourceId: 'gmail#1');
    store.debugMutableState.payments.add(p);
    final dup = paymentDupKey('A', 500, p.paymentDate, PaymentSource.usage);
    repo.removePayment('p1');
    expect(store.state.payments, isEmpty);
    expect(store.state.trashedPayments, [same(p)]);
    expect(store.state.deletedSourceIds, {'gmail#1'});
    expect(store.state.deletedDupKeys, {dup});
    repo.restorePayment('p1');
    expect(store.state.payments, [same(p)]);
    expect(store.state.deletedSourceIds, isEmpty);
    expect(store.state.deletedDupKeys, isEmpty);
    repo.removePayment('p1');
    repo.deleteFromTrash('p1');
    expect(store.state.trashedPayments, isEmpty);
    expect(store.state.deletedSourceIds, {'gmail#1'}, reason: '完全に消しても取り込みで復活させない');
  });

  test('無い ID の削除・戻す・メモ・付け替えは何もしない（保存もしない）', () {
    repo.removePayment('nope');
    repo.restorePayment('nope');
    repo.setPaymentNote('nope', 'x');
    expect(repo.moveAmazonPaymentTo('nope', 'B'), isFalse);
    store.debugMutableState.payments.add(mail('p1', 'A', 500, sourceId: 'gmail#1'));
    expect(repo.moveAmazonPaymentTo('p1', 'B'), isFalse, reason: 'Amazon の明細ではない');
    repo.renameOrMergeCard('A', 'A');
    repo.renameOrMergeCard('A', '  ');
    expect(store.revision, 0);
  });

  test('メール由来の明細のメモは sourceId でも覚え、空にすると忘れる', () {
    store.debugMutableState.payments.add(mail('p1', 'A', 500, sourceId: 'gmail#1'));
    repo.setPaymentNote('p1', ' 本 ');
    expect(store.state.paymentNotes, {'gmail#1': '本'});
    repo.setPaymentNote('p1', '');
    expect(store.state.paymentNotes, isEmpty);
  });

  test('Amazon の付け替え: そのカードに同じ日・同じ額の本物の明細があれば記録のみに戻す', () {
    final az = mail('az', 'Amazonマスター', 3000, sourceId: '${amazonSourcePrefix}o1');
    store.debugMutableState.payments.add(az);
    expect(repo.moveAmazonPaymentTo('az', 'B'), isTrue);
    Payment stored() => store.state.payments.firstWhere((p) => p.id == 'az'); // 行は差し替わる（モデルは不変。GPT 第 2 回レビュー A2）
    expect(stored().cardName, 'B');
    expect(store.state.amazonCardOverrides, {'${amazonSourcePrefix}o1': 'B'});
    store.debugMutableState.payments.add(mail('real', 'C', 3000));
    expect(repo.moveAmazonPaymentTo('az', 'C'), isFalse);
    expect(stored().cardName, 'Amazonマスター');
    expect(stored().infoOnly, isTrue);
    expect(store.state.amazonCardOverrides, isEmpty);
    expect(store.revision, 2, reason: '見送ったときも記録のみに戻したので保存する');
  });

  test('請求の月を選ぶ・取り消す（キーは sourceId）', () {
    final p = mail('b1', 'A', 9000, sourceId: 'bank#1');
    repo.setBankBillMonth(p, DateTime(2026, 11, 15));
    expect(store.state.bankBillMonths, {'bank#1': '2026-11'});
    repo.setBankBillMonth(p, null);
    expect(store.state.bankBillMonths, isEmpty);
  });

  test('締め日は 1〜31 に収める。カードを外しても明細は残す', () {
    store.debugMutableState.payments.add(mail('p1', 'A', 500));
    repo.setCardPaymentDay('A', 27);
    repo.setCardClosingDay('A', 40);
    expect(store.state.cardClosingDays['A'], 31);
    repo.setCardClosingDay('A', 0);
    expect(store.state.cardClosingDays['A'], 1);
    repo.removeCard('A');
    expect(store.state.cardPaymentDays, isEmpty);
    expect(store.state.cardClosingDays, isEmpty);
    expect(store.state.payments, hasLength(1));
  });

  test('画像: 保存まで成功したら true。保存に失敗したら前の画像に戻して false', () async {
    expect(await repo.setCardIcon('A', 'first'), isTrue);
    prefs.falseOnSet = {'flutter.saved_card_icons'};
    expect(await repo.setCardIcon('A', 'second'), isFalse);
    expect(store.state.cardIcons, {'A': 'first'});
    prefs.falseOnSet = {};
    expect(await repo.setCardIcon('A', null), isTrue);
    expect(store.state.cardIcons, isEmpty);
  });

  group('Gmail の作り直し（照合の本体は domain/gmail/reconcile.dart。中身は reconcile_test などが HouseholdHarness を通して見る）', () {
    MailPayment item(int amount, String sourceId, {PaymentSource source = PaymentSource.usage}) => (
          cardName: 'A',
          amount: amount,
          date: DateTime(2026, 12, 3, 12),
          source: source,
          sourceId: sourceId,
          note: '',
        );

    test('1 回の取引で作り直す（保存・リビジョン 1 回）。確認できたメールの明細は入れ替え、手入力は残す', () async {
      store.debugMutableState.payments
        ..add(mail('old', 'A', 500, sourceId: 'msg1#0'))
        ..add(Payment(id: 'm1', cardName: 'A', amount: 900, paymentDate: DateTime(2026, 12, 9), source: PaymentSource.manual));
      // 💡 受信日時はメールの ID（sourceId の # より前）ごと
      final r = repo.reconcilePayments([item(700, 'msg1#0')], mailReceivedAt: {'msg1': DateTime(2026, 12, 3, 13)});
      expect(r, (added: 1, removed: 1)); // 500 → 700
      expect(store.revision, 1);
      expect(store.state.payments.map((p) => (p.amount, p.source)).toSet(),
          {(700, PaymentSource.usage), (900, PaymentSource.manual)});
      final made = store.state.payments.firstWhere((p) => p.source == PaymentSource.usage);
      expect(made.id, 'old'); // 同じメールの明細は ID を引き継ぐ（Phase 6c）
      expect(made.mailReceivedAt, DateTime(2026, 12, 3, 13));
      await store.drain();
      expect(await prefs.getAll(), contains('flutter.saved_payments'));
    });

    test('削除した明細（墓石）・分割へ移した明細は戻さない', () {
      store.debugMutableState.deletedSourceIds.add('gmail#1');
      store.debugMutableState.convertedSourceIds.add('gmail#2');
      final r = repo.reconcilePayments([item(500, 'gmail#1'), item(600, 'gmail#2'), item(700, 'gmail#3')]);
      expect(r, (added: 1, removed: 0));
      expect(store.state.payments.single.sourceId, 'gmail#3');
      expect(store.state.payments.single.id, startsWith('id')); // 新しい明細の ID は渡した採番
    });

    // 💡 以前は、何も変わらなくても ID を振り直して保存していた。5 分ごとの取得で毎回「この端末での変更」になるので変えた（phase6-risks.md P2）
    test('何も変わらなければ保存しない。明細の ID も変わらない', () {
      repo.reconcilePayments([item(500, 'gmail#1')]);
      final id = store.state.payments.single.id;
      final r = repo.reconcilePayments([item(500, 'gmail#1')]);
      expect(r, (added: 0, removed: 0));
      expect(store.revision, 1);
      expect(store.state.payments.single.id, id);
    });

    test('初回の全期間取得の印は 1 回だけ保存する', () {
      repo.markGmailSynced();
      expect(store.state.gmailFirstSyncDone, isTrue);
      expect(store.revision, 1);
      repo.markGmailSynced();
      expect(store.revision, 1);
    });
  });

  test('取り込み中はどの変更も始める前に断る（何も変えない）', () async {
    final p = mail('p1', 'A', 500, sourceId: 'gmail#1');
    store.debugMutableState.payments.add(p);
    store.debugMutableState.trashedPayments.add(mail('t1', 'A', 100));
    store.debugMutableState.cardPaymentDays['A'] = 27;
    final before = HouseholdStoreSnapshot.of(store);
    store.gate.acquire('取り込み');
    final calls = <String, Object? Function()>{
      'addPayment': () => repo.addPayment(cardName: 'A', amount: 1, date: now),
      'togglePaid': () => repo.togglePaid('p1'),
      'removePayment': () => repo.removePayment('p1'),
      'restorePayment': () => repo.restorePayment('t1'),
      'deleteFromTrash': () => repo.deleteFromTrash('t1'),
      'emptyTrash': () => repo.emptyTrash(),
      'setPaymentNote': () => repo.setPaymentNote('p1', 'x'),
      'moveAmazonPaymentTo': () => repo.moveAmazonPaymentTo('p1', 'B'),
      'setBankBillMonth': () => repo.setBankBillMonth(p, DateTime(2026, 11)),
      'renameOrMergeCard': () => repo.renameOrMergeCard('A', 'B'),
      'setCardPaymentDay': () => repo.setCardPaymentDay('A', 1),
      'setCardClosingDay': () => repo.setCardClosingDay('A', 1),
      'removeCard': () => repo.removeCard('A'),
      'setInterestRate': () => repo.setInterestRate('A', 1),
      'reconcilePayments': () => repo.reconcilePayments([]),
      'markGmailSynced': () => repo.markGmailSynced(),
    };
    for (final c in calls.entries) {
      expect(c.value, throwsA(isA<DataLockedException>()), reason: c.key);
    }
    // 画像は Future を返すが、断りは呼んだ時点（以前の AppState と同じく Future の失敗として届く）
    await expectLater(repo.setCardIcon('A', 'x'), throwsA(isA<DataLockedException>()));
    expect(HouseholdStoreSnapshot.of(store), before);
    expect(store.revision, 0);
  });
}

/// 取り込み中に何も変わっていないことを見るための写し（保存する形で比べる）
class HouseholdStoreSnapshot {
  static Map<String, Object> of(HouseholdStore s) => s.persistedValues();
}
