// 💡 以前の版（公開中＝形式 1）で、カードの引き落としを処理しながら、名前を変えた・まとめた・中身を移したデータを、いまの版で開いたとき
//   （2026-12-26。独立レビュー 2 回目の 1〜9。どれも、公開中の版の本物のコードで再現したもの）。
//   印（どの請求を処理したか）に残っているのは、そのときのカードの名前・月・引いた額だけなので、変えた順番によって、どの支払いのものかが変わる。
//   期待値は手計算: 12/1 9:00 に残高 200,000 を入力し、いまは 12/29。カードは月末締め・翌月 10 日払い（11 月の買い物は 12/10 に落ちる）。
//   見比べるのは [いまの残高, 4 か月先の月末, 確認待ち…]
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/keys.dart';
import 'package:my_counter_app/domain/models/models.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  late Map<String, dynamic> v1;
  DateTime nov(int d) => DateTime(2026, 11, d);
  setUp(() async {
    now = DateTime(2026, 12, 1, 9);
    a = await clockApp(() => now);
    a.updateBalance(200000);
    now = DateTime(2026, 12, 29, 10);
    a.store.debugBumpRevision();
    for (final card in ['A', 'B']) {
      a.setCardPaymentDay(card, 10);
    }
  });
  void buy(String card, int amount, [DateTime? day]) => a.addPayment(cardName: card, amount: amount, date: day ?? nov(5));
  void draw(int amount) => expect(a.applyDraw(a.pendingDraws.singleWhere((d) => d.amount == amount).id, amount), isTrue);

  /// 以前の版の中での操作
  void rename(String from, String to) => renameInVersion1(v1, from, to);
  void drawn(String card, int amount) => handleInVersion1(v1, 'card:$card:2026-12', amount);
  void skipped(String card) => handleInVersion1(v1, 'card:$card:2026-12', null);
  void buyThere(String card, int amount, [DateTime? day]) => (v1['payments'] as List).add(rowOfVersion1(card, amount, day ?? nov(5)));
  void addCard(String card, {int day = 10}) => (v1['cardPaymentDays'] as Map)[card] = day;

  /// 以前の版で [change] をして、いまの版で開く。[noted]: いまの版が前に書いた控えがある
  Future<void> inVersion1(void Function() change, {bool noted = true}) async {
    v1 = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
    if (!noted) asOnlyVersion(1, v1);
    change();
    a = await fixedApp(now);
    await a.importJson(jsonEncode(v1));
  }

  List<int> view() => [a.effectiveBalance, a.forecastMonths(count: 4).last.end, ...[for (final d in a.pendingDraws) d.amount]..sort()];

  /// 前に処理した記録があると知らせる確認待ちの額
  List<int> noted() => [
        for (final d in a.pendingDraws)
          if (a.session.calc.pending.reflectionOf(d) == DrawReflection.maybeDrawn) d.amount,
      ]..sort();

  /// 開いて、保存して、もう一度開いても同じ
  Future<void> expectView(List<int> expected, {List<int> asking = const []}) async {
    expect([view(), noted()], [expected, asking]);
    final json = a.exportJson();
    a = await fixedApp(now);
    await a.importJson(json);
    expect([view(), noted()], [expected, asking], reason: '開き直したあと');
  }

  group('控えがある', () {
    test('A を N に変えて 5,000 を引いてから、まだの B 7,000 をまとめた: B の 7,000 は聞く', () async {
      buy('A', 5000);
      buy('B', 7000);
      await inVersion1(() {
        rename('A', 'N');
        drawn('N', 5000);
        rename('B', 'N');
      });
      await expectView([195000, 188000, 7000]);
    });
    test('引いた A を N に変えると、もう一度聞くので「残高はそのまま」。そのあと、まだの B 7,000 をまとめた', () async {
      buy('A', 5000);
      buy('B', 7000);
      draw(5000);
      await inVersion1(() {
        rename('A', 'N');
        skipped('N');
        rename('B', 'N');
      });
      await expectView([195000, 188000, 7000], asking: [7000]);
    });
    for (final (name, change) in [
      ('B 9,000 を足して、どちらも N に', () {
        buyThere('B', 9000);
        rename('A', 'N');
        rename('B', 'N');
      }),
      ('B 9,000 を足して、A に', () {
        buyThere('B', 9000);
        rename('B', 'A');
      }),
      ('新しいカード C に 9,000 を足して、A に', () {
        addCard('C');
        buyThere('C', 9000);
        rename('C', 'A');
      }),
    ]) {
      test('引いた A 5,000 がある。以前の版で、$nameまとめた: 9,000 は、引いた請求に紛れない', () async {
        buy('A', 5000);
        draw(5000);
        await inVersion1(change);
        await expectView([195000, 186000, 9000]);
      });
    }
    for (final last in ['D', 'A']) {
      test('A を C に変えて 12,000 を引いてから、$last に変えた: もう一度聞かない', () async {
        buy('A', 12000);
        await inVersion1(() {
          rename('A', 'C');
          drawn('C', 12000);
          rename('C', last);
        });
        await expectView([188000, 188000]);
      });
    }
    test('A を N に変えて 5,000 を引いてから、まだの B 7,000 にまとめた', () async {
      buy('A', 5000);
      buy('B', 7000);
      await inVersion1(() {
        rename('A', 'N');
        drawn('N', 5000);
        rename('N', 'B');
      });
      await expectView([195000, 188000, 7000]);
    });
    test('A と B をまとめて 17,000 を引いてから、C に変えた', () async {
      buy('A', 12000);
      buy('B', 5000);
      await inVersion1(() {
        rename('A', 'B');
        drawn('B', 17000);
        rename('B', 'C');
      });
      await expectView([183000, 183000]);
    });
    test('A を N に変えて、分割 8,000 の入った 15,000 を引いてから、分割を C に移した: 残りの 2 回だけ', () async {
      buy('A', 7000);
      a.addInstallment(name: 'パソコン', totalAmount: 24000, count: 3, startDate: nov(5), cardName: 'A');
      // 1 回目が 12 月、2・3 回目が 1・2 月。手数料なしの 8,000 円ずつになるように、金利の無いカードにする
      final each = a.pendingDraws.single.amount - 7000, rest = a.forecastMonths(count: 4).last.end;
      await inVersion1(() {
        rename('A', 'N');
        drawn('N', 7000 + each);
        addCard('C');
        for (final i in (v1['installments'] as List).cast<Map>()) {
          i['cardName'] = 'C';
        }
      });
      await expectView([193000 - each, rest]);
    });
    test('まだの分割を、引いた B に移してから、残りの C 404 を引いて、B と C をまとめた: 分割の分は聞く', () async {
      buy('B', 5000);
      a.setCardPaymentDay('C', 10);
      buy('C', 404);
      a.addInstallment(name: 'パソコン', totalAmount: 24000, count: 3, startDate: nov(5), cardName: 'C');
      draw(5000);
      final each = a.pendingDraws.single.amount - 404, end = a.forecastMonths(count: 4).last.end;
      await inVersion1(() {
        for (final i in (v1['installments'] as List).cast<Map>()) {
          i['cardName'] = 'B';
        }
        drawn('C', 404);
        rename('B', 'C');
      });
      // 💡 移した先の B を C にまとめたので、分割はいま C のもの（移した記録は残っていない）。404 は、C の 8,404 の一部とも読めるので、知らせて聞く
      await expectView([194596, end, each], asking: [each]);
    });
    for (final to in ['A', 'B', 'N']) {
      void merge() {
        for (final card in ['A', 'B']) {
          if (card != to) rename(card, to);
        }
      }

      void confirmed(String card, int amount) =>
          (v1['payments'] as List).add(rowOfVersion1(card, amount, DateTime(2026, 12, 10), bankId: 'k1'));
      test('A 5,000 と B 7,000 がまだ。以前の版に B の確定 7,137 が届いてから、$to にまとめた: A の 5,000 は聞く', () async {
        buy('A', 5000);
        buy('B', 7000);
        await inVersion1(() {
          confirmed('B', 7137);
          merge();
        });
        await expectView([200000, 187863, 5000, 7137]);
      });
      test('その確定を引いてから、$to にまとめた', () async {
        buy('A', 5000);
        buy('B', 7000);
        await inVersion1(() {
          confirmed('B', 7000);
          handleInVersion1(v1, 'bank:k1', 7000);
          merge();
        });
        await expectView([193000, 188000, 5000]);
      });
      test('$to にまとめてから、2 枚を合わせた確定 12,137 が届いた: 確定だけ', () async {
        buy('A', 5000);
        buy('B', 7000);
        await inVersion1(() {
          merge();
          confirmed(to, 12137);
        });
        await expectView([200000, 187863, 12137]);
      });
    }
    for (final (name, handle, end) in [('引いた', () => drawn('A', 5000), 192000), ('「残高はそのまま」にした', () => skipped('A'), 197000)]) {
      test('Amazon の 3,000（引いた）がある。以前の版で A 5,000 を$nameあとで、その注文を A に付け替えた: もう一度聞かない', () async {
        a.setCardPaymentDay('Amazonマスター', 10);
        a.reconcilePayments([
          (cardName: 'Amazonマスター', amount: 3000, date: nov(6), source: PaymentSource.usage, sourceId: 'amazon#1', note: ''),
        ], since: DateTime(2026, 10));
        draw(3000);
        buy('A', 5000);
        await inVersion1(() {
          handle();
          (v1['payments'] as List).cast<Map>().singleWhere((p) => p['sourceId'] == 'amazon#1')['cardName'] = 'A';
          (v1['amazonCardOverrides'] as Map)['amazon#1'] = 'A';
        });
        await expectView([end, end]);
      });
    }
    for (final (name, change) in [
      ('B にまとめた', () => rename('A', 'B')),
      ('その分割を B に移した', () => (v1['installments'] as List).cast<Map>().single['cardName'] = 'B'),
      ('N に変えた', () => rename('A', 'N')),
    ]) {
      test('引いた A 9,000 を、以前の版で 2 回払いに変えて、$name: 1 回目は、引いた請求で済んでいる', () async {
        buy('A', 9000);
        draw(9000);
        buy('B', 7000);
        await inVersion1(() {
          convertInVersion1(v1, 'A', 9000, 2);
          change();
        });
        await expectView([191000, 191000 - 7000 - 4500, 7000]); // 2 回目の 4,500 は 1 月
      });
    }
    // 💡 以前の版の請求の額には、カード払いの定期が入っていない。5,400 が、定期を移す前の（定期も落ちた）請求なのか、移したあとなのかは分からない
    for (final (name, isSplit, rest) in [('', false, 0), ('。そのあと 5,400 を 3 回払いにした', true, 1800 * 2)]) {
      test('以前の版で、B の定期 6,600 を A に移してから、残った 5,400 を引いた$name: 6,600 は知らせて聞く', () async {
        buy('B', 5400);
        a.addSubscription(title: '動画', amount: 6600, payDay: 5, method: 'B', startMonth: DateTime(2026, 11));
        await inVersion1(() {
          (v1['subscriptions'] as List).cast<Map>().single['method'] = 'A';
          drawn('B', 5400);
          if (isSplit) convertInVersion1(v1, 'B', 5400, 3);
        });
        await expectView([194600, 194600 - 6600 * 4 - rest, 6600], asking: [6600]); // 定期は 12〜3 月の 4 回
      });
    }
    for (final (from, to) in [('B', '家計デビット'), ('家計デビット', 'B')]) {
      test('クレジットの B 5,000 と、デビットの 3,000 を、「$to」にまとめた: いまの版ではまとめられないので、別のカードのまま', () async {
        a.setCardPaymentDay('家計デビット', 10);
        buy('家計デビット', 3000, DateTime(2026, 12, 5)); // 使ったときに、残高から引いてある
        buy('B', 5000);
        expect(view(), [197000, 192000, 5000]);
        await inVersion1(() => rename(from, to));
        await expectView([197000, 192000, 5000]);
        expect(a.cardPaymentDays.keys, containsAll(['B', '家計デビット']));
      });
    }
    for (final trips in [1, 2, 3]) {
      test('以前の版で名前を変えたデビットのカード: $trips 回行き来しても、残高は減らない', () async {
        a.setCardPaymentDay('三菱デビット', 10);
        buy('三菱デビット', 3000, DateTime(2026, 12, 5));
        a.addWithdrawal(date: DateTime(2026, 12, 20), amount: 1000); // ここで、デビットの 3,000 が残高に反映される（台帳の行は、このときの名前）
        expect(a.effectiveBalance, 196000);
        await inVersion1(() => rename('三菱デビット', '家計'));
        for (var i = 0; i < trips; i++) {
          await inVersion1(() {});
          expect(a.effectiveBalance, 196000, reason: '${i + 1} 回目');
        }
        await expectView([196000, 196000]);
      });
    }
    for (final then in ['買い物を足す', '何もしない', '取り消す']) {
      test('ゴミ箱に入れた 12,000 を、以前の版で戻した。$then: 明細はなくならない', () async {
        buy('A', 12000);
        buy('B', 3000);
        draw(3000);
        a.removePayment(a.payments.singleWhere((p) => p.amount == 12000).id);
        await inVersion1(() {
          (v1['payments'] as List).add((v1['trashedPayments'] as List).single);
          (v1['trashedPayments'] as List).clear();
          for (final key in ['deletedSourceIds', 'deletedDupKeys']) {
            (v1[key] as List).clear();
          }
        });
        await expectView([197000, 185000, 12000]);
        switch (then) {
          case '買い物を足す':
            buy('B', 500, DateTime(2026, 12, 20));
            await expectView([197000, 184500, 12000]);
          case '取り消す':
            a.undoBalanceEntry(a.balanceHistory.first.id);
            await expectView([200000, 185000, 3000, 12000]);
        }
        expect([for (final p in a.payments) p.amount], containsAll([12000, 3000]));
      });
    }

    for (final first in [true, false]) {
      test('確定 9,801 円の B（801 ＋ 9,000）を、以前の版で A にまとめた。801 円は${first ? 'その前' : 'そのあと'}に消した: まだの A 1,104 円は、確定に紛れない', () async {
        buy('A', 1104, nov(1));
        buy('B', 801, nov(26));
        buy('B', 9000);
        a.reconcilePayments([
          (cardName: 'B', amount: 9801, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k1', note: ''),
        ]);
        await inVersion1(() {
          if (!first) rename('B', 'A');
          final rows = v1['payments'] as List, row = rows.singleWhere((p) => (p as Map)['amount'] == 801);
          rows.remove(row);
          (v1['trashedPayments'] as List).add(row);
          if (first) rename('B', 'A');
        });
        await expectView([200000, 189095, 1104, 9801]);
      });
    }

    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('引いた確定 20,763 円の B（11,201 ＋ 9,603。割引 41 円）の 11,201 円を、以前の版で消して、A に 7,105 円を足した。$from を $to に: 7,105 円は聞く', () async {
        buy('B', 11201, nov(13));
        buy('B', 9603, nov(12));
        a.reconcilePayments([
          (cardName: 'B', amount: 20763, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k1', note: ''),
        ]);
        draw(20763);
        await inVersion1(() {
          final rows = v1['payments'] as List, row = rows.singleWhere((p) => (p as Map)['amount'] == 11201);
          rows.remove(row);
          (v1['trashedPayments'] as List).add(row);
          buyThere('A', 7105, nov(6));
          rename(from, to);
        });
        await expectView([179237, 172132, 7105]);
      });
    }

    // 以前の版で、処理した請求を取り消す（印・履歴の行・残高を戻す）
    void undone(String id) {
      final list = v1['balanceHistory'] as List, row = list.cast<Map>().firstWhere((e) => e['sourceKey'] == id);
      list.remove(row);
      (v1['handledDrawIds'] as List).remove(id);
      v1['currentBalance'] = (v1['currentBalance'] as int) + (row['amount'] as int);
    }

    test('引いた A 5,000 に、以前の版で B 7,000 をまとめ、取り消して、合わせた 12,000 を引き直した: どちらも済み', () async {
      buy('A', 5000);
      buy('B', 7000);
      draw(5000);
      await inVersion1(() {
        rename('B', 'A');
        undone('card:A:2026-12');
        drawn('A', 12000);
      });
      await expectView([188000, 188000]);
    });
    test('引いた B 13,600（3,200 ＋ ローン 10,400）を、以前の版でローンを A に移してから取り消し、3,200 だけを引き直した: 10,400 は聞く', () async {
      buy('B', 3200);
      a.addLoan(name: '車', principal: 10400, totalCount: 1, startMonth: DateTime(2026, 11), payDay: 14, method: 'B');
      draw(13600);
      await inVersion1(() {
        ((v1['loans'] as List).single as Map)['method'] = 'A';
        undone('card:B:2026-12');
        drawn('B', 3200);
      });
      await expectView([196800, 186400, 10400]);
    });
    test('以前の版で A の 15,200（11,100 ＋ ローン 4,100）を引いてから、11,100 を消し、まだの B 8,700 にまとめた: 8,700 は聞く', () async {
      buy('A', 11100);
      buy('B', 8700);
      a.addLoan(name: '車', principal: 4100, totalCount: 1, startMonth: DateTime(2026, 11), payDay: 14, method: 'A');
      await inVersion1(() {
        drawn('A', 15200);
        final rows = v1['payments'] as List, row = rows.singleWhere((p) => (p as Map)['amount'] == 11100);
        rows.remove(row);
        (v1['trashedPayments'] as List).add(row);
        rename('A', 'B');
      });
      await expectView([184800, 176100, 8700]);
    });
    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('口座払いのローン 9,000 を、以前の版で B に移して、B の 16,300（7,300 ＋ ローン）を引いてから、$from を $to に: ローンは済み', () async {
        buy('A', 10000);
        buy('B', 7300);
        a.addLoan(name: '車', principal: 9000, totalCount: 1, startMonth: DateTime(2026, 11), payDay: 14);
        await inVersion1(() {
          ((v1['loans'] as List).single as Map)['method'] = 'B';
          drawn('B', 16300);
          rename(from, to);
        });
        await expectView([183700, 173700, 10000]);
      });
    }
    test('確定 8,200 円（A の定期）が届いてから、以前の版で定期を口座振替に移して 11 月分を「もう引いた」に。A に移したローン 8,100 は、確定に入っていない', () async {
      a.addSubscription(title: '動画', amount: 8200, payDay: 16, method: 'A', startMonth: DateTime(2026, 11), endMonth: DateTime(2026, 11));
      a.addLoan(name: '車', principal: 8100, totalCount: 1, startMonth: DateTime(2026, 11), payDay: 6);
      a.reconcilePayments([(cardName: 'A', amount: 8200, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k', note: '')]);
      final id = a.subscriptions.single.id;
      await inVersion1(() {
        ((v1['loans'] as List).single as Map)['method'] = 'A';
        ((v1['subscriptions'] as List).single as Map)['method'] = '';
        handleInVersion1(v1, 'sub:$id:2026-11', null);
      });
      await expectView([200000, 183700, 8100, 8200]);
    });
    test('以前の版で B の 9,500 を引いてから 3 回払いにして、確定 11,363（7,900 ＋ 3,500。割引 37 円）の来ている C にまとめた: 確定は聞く', () async {
      a.setCardPaymentDay('C', 10);
      buy('B', 9500);
      buy('C', 7900);
      buy('C', 3500);
      a.reconcilePayments([(cardName: 'C', amount: 11363, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k', note: '')]);
      await inVersion1(() {
        drawn('B', 9500);
        convertInVersion1(v1, 'B', 9500, 3);
        rename('B', 'C');
      });
      // 9,500 円は引いてある。以前の版で分割にしたので、2・3 回目（3,166 円ずつ）は、以前の版と同じく 1・2 月に出る
      await expectView([190500, 172805, 11363]);
    });
    test('引いた B 1,700 とまだの A 2,300 の名前を、以前の版で入れ替えて、もう一度聞かれた 1,700 を「残高はそのまま」に。そのあとまとめた: 2,300 は知らせて聞く', () async {
      buy('A', 2300);
      buy('B', 1700);
      draw(1700);
      await inVersion1(() {
        rename('B', '仮');
        rename('A', 'B');
        rename('仮', 'A');
        skipped('A');
        rename('B', 'A');
      });
      await expectView([198300, 196000, 2300], asking: [2300]);
    });
    test('以前の版で、C のローン 305 の確定 264（割引 41 円）が届いてから、A にまとめた: ローンは確定に入っている', () async {
      a.setCardPaymentDay('A', 27);
      a.setCardPaymentDay('C', 10);
      a.addLoan(name: '小物', principal: 305, totalCount: 1, startMonth: DateTime(2026, 11), payDay: 9, method: 'C');
      await inVersion1(() {
        (v1['payments'] as List).add(rowOfVersion1('C', 264, DateTime(2026, 12, 10), bankId: 'k'));
        rename('C', 'A');
      });
      await expectView([200000, 199736, 264]);
    });

    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('以前の版で A に 6,600 と 7,600 を足して、A の確定 24,800（10,600 も入っている）が届いてから、$from を $to に: 確定で 1 回だけ', () async {
        buy('A', 10600);
        buy('B', 6400);
        await inVersion1(() {
          buyThere('A', 6600, nov(22));
          buyThere('A', 7600, nov(13));
          (v1['payments'] as List).add(rowOfVersion1('A', 24800, DateTime(2026, 12, 10), bankId: 'k'));
          rename(from, to);
        });
        await expectView([200000, 168800, 6400, 24800]);
      });
    }
    test('20 日締めの引いた A に、以前の版で 11/28 の 3,500 を足して、引いた B（月末締め）にまとめた: 3,500 は 1 月の請求で払う', () async {
      a.setCardClosingDay('A', 20);
      buy('A', 11400);
      buy('B', 9500);
      draw(11400);
      draw(9500);
      await inVersion1(() {
        buyThere('A', 3500, nov(28));
        rename('A', 'B');
      });
      await expectView([179100, 175600]);
    });

    // ── 乱数のテストで見つけた形 ──
    for (final isPaid in [true, false]) {
      test('ゴミ箱に入れた A 3,000 を、以前の版で A を N に変えてから戻した${isPaid ? '（引いた 12,000 の中身だった）' : ''}: N の明細になる', () async {
        buy('A', 9000);
        buy('A', 3000);
        if (isPaid) draw(12000);
        a.removePayment(a.payments.singleWhere((p) => p.amount == 3000).id);
        await inVersion1(() {
          rename('A', 'N');
          (v1['payments'] as List).add((v1['trashedPayments'] as List).single); // 名前は A のまま
          (v1['trashedPayments'] as List).clear();
          (v1['deletedDupKeys'] as List).clear();
        });
        expect({for (final p in a.payments) p.cardName}, {'N'});
        await expectView(isPaid ? [188000, 188000] : [200000, 188000, 12000]);
      });
    }
    test('以前の版で、B に 11,600 を足して引いたあと、まだの 500 のある A をまとめた: 1 割より近くても、500 は聞く', () async {
      await inVersion1(() {
        buyThere('B', 11600);
        drawn('B', 11600);
        buyThere('A', 500);
        rename('A', 'B');
      });
      await expectView([188400, 187900, 500], asking: [500]);
    });
    test('以前の版で足した A 6,000 を「残高はそのまま」にして、まだの B 4,000 をまとめた: どちらの分か分からないので、知らせて聞く', () async {
      await inVersion1(() {
        buyThere('A', 6000);
        skipped('A');
        buyThere('B', 4000);
        rename('A', 'B');
      });
      expect(noted(), [10000]);
      await expectView([200000, 190000, 10000], asking: [10000]);
    });
    test('以前の版で足した A 9,000 を、見込みと違う 6,000 で引いてから、まだの B 4,000 をまとめた: 額が合わないので、知らせて聞く', () async {
      await inVersion1(() {
        buyThere('A', 9000);
        drawn('A', 6000);
        buyThere('B', 4000);
        rename('A', 'B');
      });
      await expectView([194000, 181000, 13000], asking: [13000]);
    });
    test('A と B を入れ替えて、いまの A（前の B）の 7,000 を引いてから、また入れ替えた: A の 14,000 は聞く', () async {
      buy('A', 14000);
      buy('B', 7000);
      void swap() {
        rename('A', '仮');
        rename('B', 'A');
        rename('仮', 'B');
      }

      await inVersion1(() {
        swap();
        drawn('A', 7000);
        swap();
      });
      await expectView([193000, 179000, 14000]);
    });
    // ── 以前の版で新しく作ったカード（控えに無い）をまとめた（2026-12-27。乱数のテスト） ──
    void newCard(int amount, {int day = 10}) {
      addCard('C', day: day);
      buyThere('C', amount);
    }

    test('A 5,000 を引いてから、新しいカード C のまだの 9,000 を A にまとめた: 9,000 は聞く', () async {
      buy('A', 5000);
      await inVersion1(() {
        drawn('A', 5000);
        newCard(9000);
        rename('C', 'A');
      });
      await expectView([195000, 186000, 9000]);
    });
    test('新しいカード C の 9,000 を引いてから、A 5,000 にまとめた: 5,000 は聞く', () async {
      buy('A', 5000);
      await inVersion1(() {
        newCard(9000);
        drawn('C', 9000);
        rename('C', 'A');
      });
      expect(view(), [191000, 186000, 5000]);
    });
    for (final isHandledBefore in [true, false]) {
      test('A 5,000 を${isHandledBefore ? 'いまの版で' : ''}引いてから、まだの 9,000 のある新しいカード C にまとめた: 名前を変えて買い物を足したのと区別できないので、知らせて聞く', () async {
        buy('A', 5000);
        if (isHandledBefore) draw(5000);
        await inVersion1(() {
          if (!isHandledBefore) drawn('A', 5000);
          newCard(9000);
          rename('A', 'C');
        });
        await expectView([195000, 186000, 9000], asking: [9000]);
      });
    }
    test('A 5,000 を引いてから、引落日の違う新しいカード C（27 日）にまとめた: C の 9,000 は聞く', () async {
      buy('A', 5000);
      await inVersion1(() {
        drawn('A', 5000);
        newCard(9000, day: 27);
        rename('A', 'C');
      });
      await expectView([195000, 186000, 9000], asking: [9000]);
    });
    test('いまの版のゴミ箱にある A 3,000（引いた）を、以前の版で A を N に変えてから戻した: 新しい買い物ではないので、聞かない', () async {
      buy('A', 3000);
      draw(3000);
      a.removePayment(a.payments.single.id);
      await inVersion1(() {
        rename('A', 'N');
        final row = (v1['trashedPayments'] as List).removeLast() as Map;
        (v1['payments'] as List).add({...row, 'cardName': 'N'});
        for (final key in ['deletedSourceIds', 'deletedDupKeys']) {
          (v1[key] as List).clear();
        }
      });
      await expectView([197000, 197000]);
    });
    test('引いた A 3,000 を以前の版でゴミ箱に入れて、いまの版で開き、また以前の版で名前を変えてから戻した: 新しい買い物ではないので、聞かない', () async {
      buy('A', 3000);
      draw(3000);
      Map trash() => (v1['trashedPayments'] as List).removeLast() as Map;
      await inVersion1(() {
        (v1['trashedPayments'] as List).add((v1['payments'] as List).removeLast());
        rename('A', 'N');
      });
      await expectView([197000, 197000]);
      await inVersion1(() {
        rename('N', 'M');
        (v1['payments'] as List).add({...trash(), 'cardName': 'M'});
      });
      await expectView([197000, 197000]);
    });
    test('控えの範囲（7 月から）より古い、もう引いた 6 月の買い物: 名前を変えても、増えた買い物とはみなさない（知らせも残さない）', () async {
      now = DateTime(2026, 6, 20, 9);
      a = await clockApp(() => now);
      a.updateBalance(200000);
      a.setCardPaymentDay('A', 10);
      buy('A', 5000, DateTime(2026, 6, 5));
      now = DateTime(2026, 7, 12, 9);
      a.store.debugBumpRevision();
      draw(5000);
      now = DateTime(2026, 12, 1, 9);
      a.updateBalance(200000);
      buy('A', 700);
      now = DateTime(2026, 12, 29, 10);
      a.store.debugBumpRevision();
      await inVersion1(() => rename('A', 'N'));
      await expectView([200000, 199300, 700]);
      final m = jsonDecode(a.exportJson()) as Map;
      expect([m['handledDrawIds'], m['unsureDraws'], m['chargeLinks']], [['card:N:2026-07'], isEmpty, isEmpty]);
    });
    test('新しいカード C の 11/20 の 6,000 と 11/5 の 3,000 を引いてから、締め日を 15 日に変えた: 次の月に移った 6,000 は、引いた記録があると知らせる', () async {
      await inVersion1(() {
        addCard('C');
        buyThere('C', 6000, nov(20));
        buyThere('C', 3000);
        drawn('C', 9000);
        (v1['cardClosingDays'] as Map)['C'] = 15;
      });
      expect(view(), [191000, 185000]); // 3,000 は 12/10 の分（引いた）。6,000 は 1/10 の分に見えるので、そのとき聞く
      expect((jsonDecode(a.exportJson()) as Map)['unsureDraws'], {'card:C:2027-01': startsWith('card:C:2026-12')});
    });
    // ── 引いた額が、どの中身と合うか（守りを 1 つずつ外すと、ここが落ちる） ──
    for (final after in [true, false]) {
      test('A を N に変えて 5,000 を引き、N に 900 を足して、まだの B 7,000 を${after ? 'まとめた' : '、引く前にまとめて 12,000 を引いた'}: 聞くのは、まだの分だけ', () async {
        buy('A', 5000);
        buy('B', 7000);
        await inVersion1(() {
          rename('A', 'N');
          if (!after) rename('B', 'N');
          drawn('N', after ? 5000 : 12000);
          buyThere('N', 900);
          if (after) rename('B', 'N');
        });
        await expectView(after ? [195000, 187100, 7900] : [188000, 187100, 900]);
      });
    }
    for (final (name, into, asDebit) in [('家計', '家計', true), ('三菱デビット', 'N', false)]) {
      test('デビットの「$name」で 3,000 を使ってある。クレジットの B 5,000 と 1 枚（$into）にまとめて、5,000 を引いた: もう一度聞かない', () async {
        a.setCardPaymentDay(name, 10);
        if (asDebit) a.cardRepository.setCardType(name, CardType.debit);
        buy('B', 5000);
        buy(name, 3000, DateTime(2026, 12, 5));
        await inVersion1(() {
          if (name != into) rename(name, into);
          rename('B', into);
          drawn(into, 5000);
        });
        await expectView([192000, 192000]);
      });
    }
    test('引落日を変えると、引いた分割の 1 回目が次の月に見える: その月の分として引いたのは、2 回目', () async {
      a.setCardClosingDay('A', 15);
      a.setCardPaymentDay('A', 5);
      a.addInstallment(name: 'パソコン', totalAmount: 90000, count: 3, startDate: DateTime(2026, 10, 20), cardName: 'A');
      final d = a.pendingDraws.single;
      expect(d.id, 'card:A:2026-12'); // 10/16〜11/15 の利用は、12/5
      draw(d.amount);
      final end = a.forecastMonths(count: 4).last.end;
      await inVersion1(() => (v1['cardClosingDays'] as Map)['A'] = 31);
      await expectView([200000 - d.amount, end]);
    });
  });

  group('以前の版だけで使ってきた（控えが無い）', () {
    test('引いた A を N に変えて「残高はそのまま」。そのあと、まだの B 7,000 にまとめた: 決められないので、知らせて聞く', () async {
      buy('A', 5000);
      buy('B', 7000);
      draw(5000);
      await inVersion1(() {
        rename('A', 'N');
        skipped('N');
        rename('N', 'B');
      }, noted: false);
      await expectView([195000, 188000, 7000], asking: [7000]);
    });
    test('引いた A を N に変えて「残高はそのまま」。そのあと、まだの B 7,000 をまとめた', () async {
      buy('A', 5000);
      buy('B', 7000);
      draw(5000);
      await inVersion1(() {
        rename('A', 'N');
        skipped('N');
        rename('B', 'N');
      }, noted: false);
      await expectView([195000, 188000, 7000], asking: [7000]);
    });
    test('引いた A 5,000 と「残高はそのまま」にした B 7,000 をまとめた: どちらも処理してあるので、聞かない', () async {
      buy('A', 5000);
      buy('B', 7000);
      draw(5000);
      await inVersion1(() {
        skipped('B');
        rename('A', 'B');
      }, noted: false);
      await expectView([195000, 195000]);
    });
    test('引いた A を「前の A」に変え、新しい A を B に変えた: 変えた記録が上書きされているので、同じ額の請求に、前に引いた記録があると知らせる', () async {
      buy('A', 12000);
      draw(12000);
      await inVersion1(() {
        rename('A', '前の A');
        addCard('A');
        rename('A', 'B');
      }, noted: false);
      await expectView([188000, 176000, 12000], asking: [12000]);
    });
    // 💡 名前から「デビット」が消えたカードは、請求のカードとみなす（gpt_migration_test・settled_marks_test と同じ決まり）。引いてあった 3,000 を
    //   残高に戻して、1 月の請求で 1 回だけ引く。名前に残っていれば、デビットのまま
    for (final (name, type, expected) in [
      ('普段使いデビット', CardType.debit, [196000, 196000]),
      ('家計', CardType.credit, [199000, 196000]),
    ]) {
      test('デビットのカードの名前を「$name」に変えてから、いまの版と行き来した: 3,000 を引くのは 1 回だけ', () async {
        buy('三菱デビット', 3000, DateTime(2026, 12, 5));
        a.addWithdrawal(date: DateTime(2026, 12, 20), amount: 1000);
        await inVersion1(() => rename('三菱デビット', name), noted: false);
        expect(a.session.calc.billing.typeOf(name), type);
        for (var i = 0; i < 3; i++) {
          await expectView(expected);
          await inVersion1(() {});
        }
        await expectView(expected);
      });
    }
  });

  // 💡 デビットの台帳（残高から引いた額の記録）の行は、以前の版で名前を変えても、前の名前のまま残る。読むときに、いまの名前へそろえる
  //   （2026-12-27。乱数のテストで、前の名前を使い回したカードの行を、もとの明細がなくなったとみなして、開くだけで残高が 4,000 円減った）
  group('デビットの台帳の行の名前', () {
    const atm = 1000;
    final dec5 = DateTime(2026, 12, 5);
    void withdraw() => a.addWithdrawal(date: DateTime(2026, 12, 20), amount: atm); // ここで、使った分が残高に反映される
    void addDebit(String card) {
      a.setCardPaymentDay(card, 10);
      if (!card.contains('デビット')) expect(a.cardRepository.setCardType(card, CardType.debit), isTrue);
    }

    for (final noted in [true, false]) {
      final when = noted ? '控えがある' : '控えが無い';
      test('名前を変えたあとで、前の名前を別のデビットに使い、また名前を変えた（$when）: 使った 3,000 と 4,000 を 1 回だけ引く', () async {
        addDebit('Xデビット');
        buy('Xデビット', 3000, dec5);
        withdraw();
        await inVersion1(() => rename('Xデビット', 'Nデビット'), noted: noted);
        await expectView([196000, 196000]);
        addDebit('Xデビット');
        buy('Xデビット', 4000, dec5);
        withdraw();
        await expectView([191000, 191000]); // 200,000 − 3,000 − 4,000 − ATM 1,000 × 2
        await inVersion1(() => rename('Xデビット', 'Mデビット'), noted: noted);
        await expectView([191000, 191000]);
        await inVersion1(() {
          rename('Nデビット', 'tmp');
          rename('Mデビット', 'Nデビット');
          rename('tmp', 'Mデビット');
        }, noted: noted);
        await expectView([191000, 191000]);
      });

      test('以前の版で名前を変えたデビットを、クレジットに直した（$when）: 引いた 3,000 を残高に戻して、1 月の請求で引く', () async {
        addDebit('Xデビット');
        buy('Xデビット', 3000, dec5);
        withdraw();
        await inVersion1(() => rename('Xデビット', 'Nデビット'), noted: noted);
        await expectView([196000, 196000]);
        expect(a.cardRepository.setCardType('Nデビット', CardType.credit), isTrue);
        await expectView([199000, 196000]);
        expect(a.cardRepository.setCardType('Nデビット', CardType.debit), isTrue);
        await expectView([196000, 196000]);
      });

      test('以前の版で名前を変えたデビットの名前を、いまの版でもう一度変えて、以前の版と行き来した（$when）', () async {
        addDebit('Xデビット');
        buy('Xデビット', 3000, dec5);
        withdraw();
        await inVersion1(() => rename('Xデビット', 'Nデビット'), noted: noted);
        expect(a.renameOrMergeCard('Nデビット', 'Pデビット'), isNull);
        await expectView([196000, 196000]);
        await inVersion1(() {}, noted: noted);
        await expectView([196000, 196000]);
        await inVersion1(() => rename('Pデビット', 'Xデビット'), noted: noted);
        await expectView([196000, 196000]);
      });

      test('2 枚のデビットで、同じ日に同じ 3,000 を使って、以前の版で 1 枚にまとめた（$when）: 2 回分引いたまま', () async {
        addDebit('Xデビット');
        addDebit('Yデビット');
        buy('Xデビット', 3000, dec5);
        buy('Yデビット', 3000, dec5);
        withdraw();
        await expectView([193000, 193000]);
        await inVersion1(() => rename('Xデビット', 'Yデビット'), noted: noted);
        await expectView([193000, 193000]);
        expect(a.cardRepository.setCardType('Yデビット', CardType.credit), isTrue);
        await expectView([199000, 193000]);
      });
    }

    test('以前の版で名前を変えてから、メールがなくなった利用: 使った 3,000 を残高に戻さない。戻ってきても、もう引かない', () async {
      void mails(List<String> ids) => a.reconcilePayments([
            for (final id in ids)
              (cardName: 'Nデビット', amount: 3000, date: DateTime(2026, 12, 5, 14), source: PaymentSource.usage, sourceId: id, note: ''),
          ], since: nov(1), mailReceivedAt: {for (final id in ids) id: DateTime(2026, 12, 5, 14)});
      addDebit('Xデビット');
      a.reconcilePayments([
        (cardName: 'Xデビット', amount: 3000, date: DateTime(2026, 12, 5, 14), source: PaymentSource.usage, sourceId: 'd', note: ''),
      ], since: nov(1), mailReceivedAt: {'d': DateTime(2026, 12, 5, 14)});
      withdraw();
      await inVersion1(() => rename('Xデビット', 'Nデビット'));
      await expectView([196000, 196000]);
      mails([]);
      await expectView([196000, 196000]);
      await inVersion1(() {});
      await expectView([196000, 196000]);
      mails(['d']);
      await expectView([196000, 196000]);
    });

    test('以前の版がデビットの利用として引いた銀行の確定 5,000 は、名前を変えたあとも、もう一度聞かない（控えが無い）', () async {
      addDebit('Xデビット');
      withdraw();
      await inVersion1(() {
        final row = rowOfVersion1('Xデビット', 5000, DateTime(2026, 12, 10), bankId: 'k');
        (v1['payments'] as List).add(row);
        (v1['foldedDebitKeys'] as List).add('Xデビット|5000|${row['paymentDate']}|${row['source']}');
        v1['currentBalance'] = (v1['currentBalance'] as int) - 5000;
        rename('Xデビット', 'Nデビット');
      }, noted: false);
      await expectView([194000, 194000]);
    });

    test('クレジットの A とデビットを入れ替え、いまの版で開いてから、また以前の版で入れ替えて A に 4,000 を足した: 開けて、4,000 は聞く', () async {
      void swap(String x, String y) {
        rename(x, 'tmp');
        rename(y, x);
        rename('tmp', y);
      }

      addDebit('Xデビット');
      buy('A', 5000);
      draw(5000);
      buy('Xデビット', 3000, dec5);
      withdraw();
      await inVersion1(() => swap('A', 'Xデビット'));
      expect([for (final c in ['A', 'Xデビット']) a.session.calc.billing.typeOf(c)], [CardType.debit, CardType.credit]);
      await expectView([191000, 191000]);
      await inVersion1(() {
        rename('Xデビット', 'N');
        swap('A', 'N');
        buyThere('A', 4000, nov(20));
      });
      expect([for (final c in ['A', 'N']) a.session.calc.billing.typeOf(c)], [CardType.credit, CardType.debit]);
      await expectView([191000, 187000, 4000]);
    });

    test('まだ使っていないクレジットの A と、3,000 を使ったデビットの名前を入れ替えてから、「A」の名前をまた変えた: デビットのまま', () async {
      addDebit('Xデビット');
      buy('Xデビット', 3000, dec5);
      await inVersion1(() {
        rename('A', 'tmp');
        rename('Xデビット', 'A');
        rename('tmp', 'Xデビット');
        buyThere('A', 4000, dec5);
        rename('A', 'N');
      });
      expect(a.session.calc.billing.typeOf('N'), CardType.debit);
      expect({for (final p in a.payments) p.cardName}, {'N'});
      await expectView([200000 - 3000 - 4000, 200000 - 3000 - 4000]); // 翌月の請求には出ない
    });

    test('以前の版で A を引いて（このとき、デビットの 3,000 も残高に反映される）から、入れ替えて名前を変えた: 3,000 は 1 回だけ引く', () async {
      addDebit('Xデビット');
      buy('A', 5000);
      buy('Xデビット', 3000, dec5);
      await inVersion1(() {
        drawn('A', 5000);
        v1['currentBalance'] = (v1['currentBalance'] as int) - 3000;
        (v1['foldedDebitKeys'] as List).add('Xデビット|3000|${dec5.toIso8601String()}|${PaymentSource.manual.index}');
        rename('A', 'tmp');
        rename('Xデビット', 'A');
        rename('tmp', 'Xデビット');
        rename('Xデビット', 'N');
      });
      await expectView([192000, 192000]);
    });
  });

  // 💡 乱数のテストで、守りを 1 つ外したときにだけ違いの出たものを、手計算にした（2026-12-27）
  group('続けて変えた', () {
    void amazonOrder() {
      a.setCardPaymentDay('Amazonマスター', 10);
      a.setCardPaymentDay('三井OLIVE', 10);
      a.reconcilePayments([
        (cardName: 'Amazonマスター', amount: 5000, date: nov(8), source: PaymentSource.usage, sourceId: 'amazon#1', note: ''),
      ], since: DateTime(2026, 10));
      buy('Amazonマスター', 9000);
      draw(14000);
    }

    void moveOrder(String card) {
      (v1['payments'] as List).cast<Map>().singleWhere((p) => p['sourceId'] == 'amazon#1')['cardName'] = card;
      (v1['amazonCardOverrides'] as Map)['amazon#1'] = card;
    }

    test('分割の 1 回目 4,000 を引いてある。以前の版で 12 月の 11,000 を引いてから、締め日を 20 日にした: 残りは 1 月の 4,000 だけ', () async {
      a.addInstallment(name: 'パソコン', totalAmount: 12000, count: 3, startDate: DateTime(2026, 10, 23), cardName: 'A');
      buy('A', 7000, nov(19));
      draw(4000);
      await inVersion1(() {
        drawn('A', 11000);
        (v1['cardClosingDays'] as Map)['A'] = 20;
      });
      await expectView([185000, 181000]);
    });

    test('引いた Amazon の 5,000 を、以前の版で三井OLIVE に付け替えて、もう一度引いた: 残高は引いたまま・もう聞かない', () async {
      amazonOrder();
      await inVersion1(() {
        moveOrder('三井OLIVE');
        drawn('三井OLIVE', 5000);
      });
      await expectView([181000, 181000]);
    });

    test('三井OLIVE の 7,000 を引いてから、引いた Amazon の 5,000 をそこに付け替え、名前を変えた: もう聞かない', () async {
      amazonOrder();
      buy('三井OLIVE', 7000);
      await inVersion1(() {
        drawn('三井OLIVE', 7000);
        moveOrder('三井OLIVE');
        rename('三井OLIVE', 'N');
      });
      await expectView([179000, 179000]);
    });

    test('Amazonマスターの 9,000 を引いて、引いた三井OLIVE の 9,700 とまとめ、名前を変えたあとで、2 枚分の確定 18,800 が届いた: もう済んでいる', () async {
      a.setCardPaymentDay('Amazonマスター', 10);
      a.setCardPaymentDay('三井OLIVE', 10);
      buy('三井OLIVE', 9700);
      draw(9700);
      buy('Amazonマスター', 9000);
      await inVersion1(() {
        drawn('Amazonマスター', 9000);
        rename('Amazonマスター', '三井OLIVE');
        rename('三井OLIVE', 'N');
        (v1['payments'] as List).add(rowOfVersion1('N', 18800, DateTime(2026, 12, 10), bankId: 'k'));
      });
      await expectView([181300, 181300]);
    });

    test('確定 8,000 の届いている 1 月の B に、以前の版で作ったカードの 3,000 をまとめた: 3,000 は確定に入っていない', () async {
      buy('B', 8000, DateTime(2026, 12, 21));
      a.reconcilePayments([
        (cardName: 'B', amount: 8000, date: DateTime(2027, 1, 12), source: PaymentSource.bank, sourceId: 'k', note: ''),
      ], since: DateTime(2026, 10));
      await expectView([200000, 192000]);
      await inVersion1(() {
        addCard('C');
        buyThere('C', 3000, DateTime(2026, 12, 3));
        rename('C', 'B');
      });
      await expectView([200000, 189000]);
    });

    test('クレジットの A とデビットを入れ替えて、定期 5,600 を A（いまはデビット）に移した: 引いた 5,000 はそのまま・5,600 は毎月 20 日', () async {
      a.setCardPaymentDay('Xデビット', 10);
      a.addSubscription(title: '動画', amount: 5000, payDay: 27, method: 'A', startMonth: DateTime(2026, 11));
      draw(5000);
      a.addSubscription(title: '音楽', amount: 5600, payDay: 20, method: 'A', startMonth: DateTime(2026, 12));
      await inVersion1(() {
        rename('A', 'tmp');
        rename('Xデビット', 'A');
        rename('tmp', 'Xデビット');
        (v1['subscriptions'] as List).cast<Map>().singleWhere((c) => c['amount'] == 5600)['method'] = 'A';
      });
      await expectView([195000, 195000 - 5000 * 3 - 5600 * 4, 5600]); // 動画は 1〜3 月の請求、音楽は 12〜3 月
    });

    test('中身が定期 5,100 だけの A を引いて、以前の版で定期をデビットに移してから、A と B の名前を入れ替えた: 定期は 12 月から毎月 10 日に出る', () async {
      a.setCardPaymentDay('Xデビット', 10);
      a.setCardPaymentDay('B', 27);
      a.addSubscription(title: '動画', amount: 5100, payDay: 10, method: 'A', startMonth: DateTime(2026, 11));
      buy('B', 8000, DateTime(2026, 12, 15));
      draw(5100);
      await inVersion1(() {
        (v1['subscriptions'] as List).cast<Map>().single['method'] = 'Xデビット';
        rename('A', 'tmp');
        rename('B', 'A');
        rename('tmp', 'B');
      });
      await expectView([194900, 194900 - 8000 - 5100 * 4, 5100]);
      expect((a.cardPaymentDays['A'], a.cardPaymentDays['B']), (27, 10));
    });

    for (final method in ['', kManualPayMethod]) {
      test('中身が定期 5,100 だけの A を引いて、以前の版で定期を${method.isEmpty ? '口座振替' : '手動払い'}に移してから、A の名前を変えた: 引いた回は、もう出ない', () async {
        a.addSubscription(title: '動画', amount: 5100, payDay: 10, method: 'A', startMonth: DateTime(2026, 11));
        draw(5100);
        await inVersion1(() {
          (v1['subscriptions'] as List).cast<Map>().single['method'] = method;
          rename('A', 'N');
        });
        await expectView([194900, 194900 - 5100 * 4, 5100]); // 12/10 の分から、口座で
      });
    }

    test('中身が定期とローンだけの A とデビットを入れ替え、デビットの方を N に変えてから、定期だけを N に移した: ローンは「Xデビット」の請求のまま', () async {
      a.setCardPaymentDay('Xデビット', 10);
      a.addSubscription(title: '動画', amount: 3900, payDay: 5, method: 'A', startMonth: DateTime(2026, 12));
      a.addSubscription(title: '保険', amount: 2400, payDay: 5, method: 'Xデビット', startMonth: DateTime(2027, 1));
      a.addLoan(name: '車', principal: 100000, totalCount: 10, payDay: 5, method: 'A', startMonth: nov(1));
      draw(10000);
      await inVersion1(() {
        rename('A', 'tmp');
        rename('Xデビット', 'A');
        rename('tmp', 'Xデビット');
        rename('A', 'N');
        ((v1['subscriptions'] as List).firstWhere((s) => (s as Map)['title'] == '動画') as Map)['method'] = 'N';
      });
      // 定期は、デビットの N で 12/7 から毎月 3,900（12 月〜3 月の 4 回）。保険 2,400 は 1〜3 月の 3 回。ローンは 1〜3 月の 3 回
      await expectView([190000, 190000 - 3900 * 4 - 2400 * 3 - 10000 * 3, 3900]);
      expect({for (final l in a.loans) l.method, for (final s in a.subscriptions) s.method}, {'Xデビット', 'N'});
    });

    for (final last in ['A', 'Xデビット']) {
      test('定期 7,300 だけのクレジットの A と、デビットを入れ替えて、「$last」の名前をまた変えた: 引いた回は済んだまま・残りは 1 月の請求から', () async {
        a.setCardPaymentDay('Xデビット', 10);
        a.addSubscription(title: '動画', amount: 7300, payDay: 5, method: 'A', startMonth: DateTime(2026, 11));
        buy('Xデビット', 3000, DateTime(2026, 12, 3));
        draw(7300);
        await inVersion1(() {
          rename('A', 'tmp');
          rename('Xデビット', 'A');
          rename('tmp', 'Xデビット');
          rename(last, 'N');
        });
        await expectView([189700, 189700 - 7300 * 3]);
      });
    }
  });

  test('以前の版で Amazonマスターの 7,600 を B にまとめ、三井OLIVE の名前を変えてから、三井の確定 3,700 が届いた: 7,600 は B で払う', () async {
    a.setCardPaymentDay('三井OLIVE', 10);
    a.setCardPaymentDay('Amazonマスター', 10);
    buy('三井OLIVE', 3600, DateTime(2026, 12, 21));
    buy('Amazonマスター', 7600, DateTime(2026, 12, 14));
    await inVersion1(() {
      rename('Amazonマスター', 'B');
      rename('三井OLIVE', 'N');
      (v1['payments'] as List).add(rowOfVersion1('N', 3700, DateTime(2027, 1, 12), bankId: 'k'));
    });
    await expectView([200000, 200000 - 3700 - 7600]);
  });

  group('デビットの名前を、以前の版で「デビット」の付かない名前に変えた（以前の版では、クレジットの請求になる）', () {
    void debit(List<(int, DateTime)> uses) {
      a.setCardPaymentDay('Xデビット', 10);
      for (final (amount, day) in uses) {
        buy('Xデビット', amount, day);
      }
    }

    for (final folded in [false, true]) {
      test('12/5 に使った 3,000 を、以前の版の 1/12 の請求で引いた（${folded ? '残高に反映したあと' : 'まだ残高に反映する前'}）', () async {
        debit([(3000, DateTime(2026, 12, 5))]);
        if (folded) a.addWithdrawal(date: DateTime(2026, 12, 20), amount: 1000);
        now = DateTime(2027, 1, 13, 10);
        await inVersion1(() {
          rename('Xデビット', 'N');
          handleInVersion1(v1, 'card:N:2027-01', 3000);
        });
        // まだ反映していなければ 1 回だけ引く。反映してあった分は、以前の版が自分で 2 回引いている（その残高のまま）
        await expectView(folded ? [193000, 193000] : [197000, 197000]);
      });
    }
    test('12/3 に使った 4,000 は、まだ以前の版の請求で引いていない: 使った日に引く', () async {
      debit([(3000, DateTime(2026, 12, 2)), (4000, DateTime(2026, 12, 3))]);
      await inVersion1(() => rename('Xデビット', 'N'));
      await expectView([193000, 193000]);
    });
    test('デビットで払う定期 7,300 を、以前の版の請求で引いた: 11 月の回は済み・12 月の回からは聞く', () async {
      debit([]);
      a.addSubscription(title: '動画', amount: 7300, payDay: 5, method: 'Xデビット', startMonth: DateTime(2026, 11));
      final before = view();
      await inVersion1(() {
        rename('Xデビット', 'N');
        drawn('N', 7300);
      });
      expect(before, [200000, 200000 - 7300 * 4, 7300, 7300]); // 11 月の回は、残高を入力する前なので見込みでは引かない
      await expectView([192700, 200000 - 7300 * 5, 7300]);
    });
  });

  group('いまの版でデビットにしたカード（以前の版では、クレジットの請求になる）', () {
    final dec5 = DateTime(2026, 12, 5);
    setUp(() {
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      now = DateTime(2027, 1, 13, 10);
    });
    void drawnThere(String card, String month, int amount) => handleInVersion1(v1, 'card:$card:$month', amount);

    test('12/5 に使った 3,000 を、以前の版の 1/12 の請求で引いた: もう引かない', () async {
      buy('A', 3000, dec5);
      await expectView([197000, 197000]);
      await inVersion1(() => drawnThere('A', '2027-01', 3000));
      await expectView([197000, 197000]);
      // クレジットに直しても、済んだまま。デビットに戻しても同じ
      expect(a.cardRepository.setCardType('A', CardType.credit), isTrue);
      await expectView([197000, 197000]);
      expect(a.cardRepository.setCardType('A', CardType.debit), isTrue);
      await expectView([197000, 197000]);
    });
    test('そのあと 1/8 に使った 4,000 は、使った日に引く', () async {
      buy('A', 3000, dec5);
      buy('A', 4000, DateTime(2027, 1, 8));
      await inVersion1(() => drawnThere('A', '2027-01', 3000));
      await expectView([193000, 193000]);
    });
    test('「残高はそのまま」にした: 3,000 は、もう引いてある', () async {
      buy('A', 3000, dec5);
      await inVersion1(() => handleInVersion1(v1, 'card:A:2027-01', null));
      await expectView([200000, 200000]);
    });
    test('引いてから、以前の版で N に変えた', () async {
      buy('A', 3000, dec5);
      await inVersion1(() {
        drawnThere('A', '2027-01', 3000);
        rename('A', 'N');
      });
      await expectView([197000, 197000]);
    });
    test('デビットで払う定期 7,300（12 月から）を、以前の版の 1/12 の請求で引いた: 12 月の回は済み', () async {
      a.addSubscription(title: '動画', amount: 7300, payDay: 5, method: 'A', startMonth: DateTime(2026, 12));
      await expectView([200000, 200000 - 7300 * 5, 7300, 7300]);
      await inVersion1(() => drawnThere('A', '2027-01', 7300));
      await expectView([192700, 200000 - 7300 * 5, 7300]);
    });
    test('12/7 の定期をいまの版で済ませてから、以前の版でも 12 月の利用 3,000 と一緒に引いた', () async {
      a.addSubscription(title: '動画', amount: 7300, payDay: 5, method: 'A', startMonth: DateTime(2026, 12), endMonth: DateTime(2026, 12));
      buy('A', 3000, dec5);
      draw(7300);
      await expectView([189700, 189700]);
      // 7,300 も 3,000（定期を処理したときに残高に反映してある）も、以前の版が自分でもう一度引いている。残高はそのまま
      await inVersion1(() => drawnThere('A', '2027-01', 10300));
      await expectView([179400, 179400]);
    });
  });

  group('カードで払っていた定期・ローンを口座払いに移してから、残った分割の 3,400 だけを引いて、分割も B に移した', () {
    setUp(() {
      // 11/10 に 20,400 を 6 回払い（12/10 から 3,400 ずつ）。11 月から毎月 7,300 も A で払っていた（12/10 に 10,700）
      a.addInstallment(name: '椅子', totalAmount: 20400, count: 6, cardName: 'A', startDate: nov(10));
    });
    void moveInstallment({int monthly = 3400}) => ((v1['installments'] as List).single as Map)
      ..['cardName'] = 'B'
      ..['monthlyAmount'] = monthly;

    for (final (name, amount, monthly) in [('', 3400, 3400), ('。移した先の手数料で、毎月の額が変わった', 3400, 3600)]) {
      test('ローン$name: 12/7 の 7,300 は聞く', () async {
        a.addLoan(name: '車', principal: 73000, totalCount: 10, payDay: 5, method: 'A', startMonth: nov(1));
        await inVersion1(() {
          ((v1['loans'] as List).single as Map)['method'] = '';
          drawn('A', amount);
          moveInstallment(monthly: monthly);
        });
        await expectView([196600, 196600 - 7300 * 4 - monthly * 3, 7300]);
      });
    }
    test('定期: 11/5 と 12/7 の 7,300 は聞く（残高を入力する前の 11/5 は、見込みでは引かない）', () async {
      a.addSubscription(title: '動画', amount: 7300, payDay: 5, method: 'A', startMonth: nov(1));
      await inVersion1(() {
        ((v1['subscriptions'] as List).single as Map)['method'] = '';
        drawn('A', 3400);
        moveInstallment();
      });
      await expectView([196600, 196600 - 7300 * 4 - 3400 * 3, 7300, 7300]);
    });
  });

  // ── 独立レビュー 3 回目（2026-12-27） ──
  /// 以前の版が、デビットの利用とみなして残高から引いた（ATM の引き出しなどで残高が動いたとき）
  void foldedThere(String card, int amount, DateTime date) {
    (v1['foldedDebitKeys'] as List).add(paymentDupKey(card, amount, date, PaymentSource.manual));
    v1['currentBalance'] = (v1['currentBalance'] as int) - amount;
  }

  /// 以前の版で、利用のお知らせのメールが届いた
  void mailThere(String card, int amount, DateTime date) =>
      (v1['payments'] as List).add({...rowOfVersion1(card, amount, date), 'source': PaymentSource.usage.index, 'sourceId': 'm$amount'});

  group('引かれ方の違うカードを、以前の版で 1 枚にまとめた（いまの版では、別のカードのまま）', () {
    final dec10 = DateTime(2026, 12, 10), dec23 = DateTime(2026, 12, 23);
    setUp(() => a.setCardPaymentDay('Xデビット', 10));

    for (final into in ['A', '家計']) {
      void merge() {
        rename('Xデビット', into);
        if (into != 'A') rename('A', into);
      }

      test('デビットの 7,000 と A の 4,500 を「$into」にまとめて、1/12 の 11,500 を引いた: どちらも済み', () async {
        buy('Xデビット', 7000, dec23);
        buy('A', 4500, dec10);
        await expectView([193000, 188500]);
        await inVersion1(() {
          merge();
          handleInVersion1(v1, 'card:$into:2027-01', 11500);
        });
        await expectView([188500, 188500]);
        // 引き落としを取り消すと、どちらも、まだに戻る（デビットの 7,000 は使った日に引く）
        a.undoBalanceEntry('v1-card:$into:2027-01');
        await expectView([193000, 188500]);
      });
      test('A は空: 7,000 だけの請求を引いた', () async {
        buy('Xデビット', 7000, dec23);
        await inVersion1(() {
          merge();
          handleInVersion1(v1, 'card:$into:2027-01', 7000);
        });
        await expectView([193000, 193000]);
      });
      test('A は 11/5 からの定期 5,600 だけ。11 月の利用 7,000 と合わせて 12,600 を引いた・7,000 だけを引いた', () async {
        buy('Xデビット', 7000);
        a.addSubscription(title: '動画', amount: 5600, payDay: 5, method: 'A', startMonth: nov(1));
        final json = a.exportJson();
        await inVersion1(() {
          merge();
          drawn(into, 12600);
        });
        await expectView([187400, 187400 - 5600 * 3]); // 1・2・3 月
        a = await fixedApp(now);
        await a.importJson(json);
        await inVersion1(() {
          merge();
          drawn(into, 7000);
        });
        // 以前の版の見込みには、カード払いの定期が入っていない。定期の分も引いたのかは分からないので、知らせて聞く
        await expectView([193000, 193000 - 5600 * 4, 5600], asking: [5600]);
      });
    }
    test('デビットの方に、12 月からの定期 700 もある: 表示より 700 多い 12,200 を引いた: 12 月の 700 も済み', () async {
      buy('Xデビット', 7000, dec23);
      buy('A', 4500, dec10);
      a.addSubscription(title: '動画', amount: 700, payDay: 5, method: 'Xデビット', startMonth: DateTime(2026, 12));
      await inVersion1(() {
        rename('Xデビット', 'A');
        handleInVersion1(v1, 'card:A:2027-01', 12200);
      });
      await expectView([187800, 187800 - 700 * 3]);
    });
    test('いまの版でデビットにした X を A にまとめて、合わせて引いた', () async {
      a.setCardPaymentDay('X', 10);
      expect(a.cardRepository.setCardType('X', CardType.debit), isTrue);
      buy('X', 7000, dec23);
      buy('A', 4500, dec10);
      await inVersion1(() {
        rename('X', 'A');
        handleInVersion1(v1, 'card:A:2027-01', 11500);
      });
      await expectView([188500, 188500]);
    });

    for (final then in ['', 'B', '家計']) {
      test('A の 10,400 をデビットにまとめて、残高から引かれた${then.isEmpty ? '' : '。そのあとデビットを「$then」に変えた'}: 1/12 の請求で 1 回だけ引く', () async {
        buy('A', 10400, dec10);
        await inVersion1(() {
          rename('A', 'Xデビット');
          foldedThere('Xデビット', 10400, dec10);
          if (then.isNotEmpty) rename('Xデビット', then);
        });
        await expectView([200000, 189600]);
      });
    }
    test('同じく、残高を入力した時刻の記録が無いデータ: もう引いたとみなす', () async {
      buy('A', 10400, dec10);
      await inVersion1(() {
        rename('A', 'Xデビット');
        foldedThere('Xデビット', 10400, dec10);
        v1['balanceEnteredAt'] = null;
      });
      await expectView([189600, 189600]);
    });
  });

  group('以前の版で届いたメールの明細', () {
    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('引いた B 5,000 と、A に 7,800 のお知らせ。$from を $to にまとめた: 7,800 は聞く', () async {
        buy('B', 5000);
        draw(5000);
        await inVersion1(() {
          mailThere('A', 7800, nov(7));
          rename(from, to);
        });
        await expectView([195000, 187200, 7800]);
      });
      test('B の確定 5,000 も以前の版で届いて引いた。$from を $to にまとめた: 7,800 は聞く', () async {
        buy('B', 5000);
        await inVersion1(() {
          (v1['payments'] as List).add(rowOfVersion1('B', 5000, DateTime(2026, 12, 10), bankId: 'k'));
          handleInVersion1(v1, 'bank:k', 5000);
          mailThere('A', 7800, nov(7));
          rename(from, to);
        });
        await expectView([195000, 187200, 7800]);
      });
    }
    for (final (from, to) in [('A', 'B'), ('B', 'A')]) {
      test('B は、中身の無い確定 5,000 だけが届いて引いた。まだの A 7,800 がある。$from を $to にまとめた: 7,800 は聞く', () async {
        buy('A', 7800);
        await inVersion1(() {
          (v1['payments'] as List).add(rowOfVersion1('B', 5000, DateTime(2026, 12, 10), bankId: 'k'));
          handleInVersion1(v1, 'bank:k', 5000);
          rename(from, to);
        });
        // 5,000 の確定に 7,800 は入らない。ただ、どちらのカードに届いた確定かは残っていないので、前に処理した記録があると知らせる
        await expectView([195000, 187200, 7800], asking: [7800]);
      });
    }
    test('登録していない名前 Z で 7,800 のお知らせ。引いた A 5,000 にまとめた: 7,800 は聞く', () async {
      buy('A', 5000);
      draw(5000);
      await inVersion1(() {
        mailThere('Z', 7800, nov(7));
        rename('Z', 'A');
      });
      await expectView([195000, 187200, 7800]);
    });
    test('B の確定 10,400（9,600 と 800）が届いて引いてから、締め日を 20 日に変えた: もう引かない', () async {
      buy('B', 9600, nov(22));
      buy('B', 800);
      await inVersion1(() {
        (v1['payments'] as List).add(rowOfVersion1('B', 10400, DateTime(2026, 12, 10), bankId: 'k'));
        handleInVersion1(v1, 'bank:k', 10400);
        (v1['cardClosingDays'] as Map)['B'] = 20;
      });
      await expectView([189600, 189600]);
    });
    test('B の確定 2,900 が届いてから、A のローン 12,000 を B に移した: 確定には入っていないので聞く', () async {
      buy('B', 2900);
      buy('A', 7200);
      a.addLoan(name: '車', principal: 120000, totalCount: 10, payDay: 5, method: 'A', startMonth: nov(1));
      await inVersion1(() {
        (v1['payments'] as List).add(rowOfVersion1('B', 2900, DateTime(2026, 12, 10), bankId: 'k'));
        ((v1['loans'] as List).single as Map)['method'] = 'B';
      });
      await expectView([200000, 200000 - 2900 - 7200 - 12000 * 4, 2900, 7200, 12000]);
    });
    test('同じく、ローンを移してから、合わせた確定 14,900 が届いた: 確定で払う', () async {
      buy('B', 2900);
      buy('A', 7200);
      a.addLoan(name: '車', principal: 120000, totalCount: 10, payDay: 5, method: 'A', startMonth: nov(1));
      await inVersion1(() {
        ((v1['loans'] as List).single as Map)['method'] = 'B';
        (v1['payments'] as List).add(rowOfVersion1('B', 14900, DateTime(2026, 12, 10), bankId: 'k'));
      });
      await expectView([200000, 200000 - 7200 - 12000 * 4 - 2900, 7200, 14900]);
    });
  });

  test('20 日締めの B の 11/23 の 10,000 を、以前の版で月末締めにして 12/10 に引いてから、15 日締めに変えた: 知らせて聞く', () async {
    a.setCardClosingDay('B', 20);
    buy('B', 10000, nov(23));
    now = DateTime(2027, 1, 13, 10);
    await inVersion1(() {
      (v1['cardClosingDays'] as Map)['B'] = 31;
      drawn('B', 10000);
      (v1['cardClosingDays'] as Map)['B'] = 15;
    });
    // 引いたときの締め日は残っていないので、いまの設定で出る 1 月の請求と同じものかは分からない
    await expectView([190000, 180000, 10000], asking: [10000]);
  });
  test('引いた 15 日締めの A 9,000 と月末締めの B 7,000 を、B → A → N にまとめて、11/28 の 5,000 を足した: 1 月の請求で払う', () async {
    a.setCardClosingDay('A', 15);
    buy('A', 9000);
    buy('B', 7000);
    draw(9000);
    draw(7000);
    await inVersion1(() {
      rename('B', 'A');
      rename('A', 'N');
      buyThere('N', 5000, nov(28));
    });
    await expectView([184000, 179000]);
  });

  // 独立レビュー 4 回目（2026-12-27）。いまの版だけで同じことをする形は put_back_test.dart
  group('来ている確定に入りきらない・別の 1 件にしておいた支払いは、以前の版で何をしても残る', () {
    void bank(String card, int amount) =>
        a.reconcilePayments([(cardName: card, amount: amount, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k', note: '')]);
    void rent(int amount) => a.addSubscription(title: '家賃', amount: amount, payDay: 5, method: '', startMonth: nov(1), endMonth: nov(1));
    void payRentBy(String card) => ((v1['subscriptions'] as List).single as Map)['method'] = card;

    // いまの版で、A（5,000。確定 10,000）に、まだの B 4,000 をまとめてある: 200,000 − 10,000 − 4,000
    for (final (name, change) in <(String, void Function())>[
      ('A を三井カードに変えた', () => rename('A', '三井カード')),
      ('A を N に変えた', () => rename('A', 'N')),
      ('A の引落日を 12 日にした', () => (v1['cardPaymentDays'] as Map)['A'] = 12),
      ('何もしていない', () {}),
    ]) {
      test('まとめて別にしておいた B の 4,000: $name', () async {
        buy('A', 5000);
        bank('A', 10000);
        buy('B', 4000);
        a.renameOrMergeCard('B', 'A');
        await inVersion1(change);
        await expectView([200000, 186000, 4000, 10000]);
      });
    }

    test('口座払いの家賃 30,000 を、中身の分からない確定 7,900 の A に移した: 別に払う', () async {
      rent(30000);
      bank('A', 7900);
      await inVersion1(() => payRentBy('A'));
      await expectView([200000, 162100, 7900, 30000]);
    });

    test('口座払いの家賃 20,000 を、確定 17,900（中身 11,000）の A に移した: 別に払う', () async {
      buy('A', 11000);
      rent(20000);
      bank('A', 17900);
      await inVersion1(() => payRentBy('A'));
      await expectView([200000, 162100, 17900, 20000]);
    });
  });
}
