// 💡 以前の版（公開中＝形式 1）でカードの名前を変えた・まとめたデータを、いまの版で開いたとき（2026-12-26。独立レビュー F1〜F7）。
//   期待値は手計算: どれも 12/1 9:00 に残高 200,000 を入力し、いまは 12/29。カードは月末締め・翌月 10 日払い（11 月の買い物は 12/10 に落ちる）。
//   test/fixtures/old_names/ は、公開中の版（58d564a）の本物のコードで操作して保存したもの（作り方は同じ場所の gen_v1.dart.txt・gen2_v1.dart.txt。
//   「v1」は、公開中の版で見えていた値）。ほかは、いまの版の控えのあるデータを support/old_app.dart で以前の版の形にする
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/pending/pending.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/domain/rules/row_records.dart';
import 'package:my_counter_app/ui/features/balance/view_models/balance_actions_view_model.dart' show drawReflectionTextOf;

import 'support/household_harness.dart';
import 'support/old_app.dart';
import 'support/test_app.dart';

/// 1×1 の PNG
const _icon = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late HouseholdHarness a;
  DateTime nov(int d) => DateTime(2026, 11, d);
  final dec10 = DateTime(2026, 12, 10);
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
  void draw(int amount, {int? actual}) => expect(a.applyDraw(a.pendingDraws.singleWhere((d) => d.amount == amount).id, actual ?? amount), isTrue);
  void skip(int amount) => expect(a.skipDraw(a.pendingDraws.singleWhere((d) => d.amount == amount).id), isTrue);
  void mails(List<(String card, int amount, DateTime date, PaymentSource source, String id)> list) => a.reconcilePayments([
        for (final (card, amount, date, source, id) in list)
          (cardName: card, amount: amount, date: date, source: source, sourceId: id, note: ''),
      ], since: DateTime(2026, 9), mailReceivedAt: {for (final m in list) m.$5: m.$3});
  List<int> due() => [for (final d in a.pendingDraws) d.amount]..sort();

  /// いまの残高・今月末・確認待ち
  List<int> view() => [a.effectiveBalance, a.thisMonthBalance, ...due()];

  /// 確認待ちの [amount] に添える文（前に処理した記録がある、と知らせる）
  String noteOf(int amount) {
    final d = a.pendingDraws.singleWhere((d) => d.amount == amount), pending = a.session.calc.pending;
    expect(pending.reflectionOf(d), DrawReflection.maybeDrawn);
    return drawReflectionTextOf(DrawReflection.maybeDrawn, a.balanceEnteredAt,
        earlier: pending.earlierDrawFor(d), isPart: pending.unsureDrawFor(d) != null);
  }

  Future<void> throughVersion1(void Function(Map<String, dynamic> m) change, {bool noted = true}) async {
    final m = toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>);
    if (!noted) asOnlyVersion(1, m);
    change(m);
    a = await fixedApp(now);
    await a.importJson(jsonEncode(m));
  }

  /// 開いて、保存して、もう一度開いても同じ
  Future<void> expectView(List<int> expected) async {
    expect(view(), expected);
    final json = a.exportJson();
    a = await fixedApp(now);
    await a.importJson(json);
    expect(view(), expected, reason: '開き直したあと');
  }

  group('以前の版だけで使ってきたデータ（控えが無い）', () {
    // [いまの残高, 今月末, 来月末, 確認待ち…]
    final expected = <String, Map<String, List<int>>>{
      'v1': {
        // ── 名前を変えただけ ──
        'actual-less-false': [189000, 189000, 189000], // 8,000 + 3,000 + 1,000 を、実際の 11,000 で引いた（名前は変えていない）
        'sub-false': [188000, 188000, 186500], // 12,000 を引いた。カード払いの定期 1,500 は、来月から
        // 💡 名前を変えたのが、引く前か後かの記録は無い。引いた 12,000 に定期が入っていないことは分かるが、済んだとは言えないので、知らせて聞く
        //   （2026-12-28。GPT 第 5 回レビュー R2。それまでは、何も言わずに済んだことにしていた）
        'sub-true': [188000, 186500, 185000, 1500],
        'half-year': [145000, 145000, 145000], // 11,000 × 5 か月。毎月同じように合わないのは、まとめた請求の残りではない
        // 12,000 を、実際の 12,340 で引いた。額が違うので、済みと決めずに聞く（187,660 − 12,000。2026-12-28 まで [187660, 187660, 187660]。GPT 第 6 回 F4 の決定）
        'pure-actual-more': [187660, 175660, 175660, 12000],
        // 名前を変えたあとの「残高はそのまま」は、何を確かめたのかの記録が無い。公開中の版も、もう一度聞いていた（2026-12-28。R3）
        'pure-skip': [200000, 188000, 188000, 12000],
        'twice': [188000, 188000, 188000], // 2 回変えた
        'back': [188000, 188000, 188000], // 変えて戻した
        // ── 済んだ請求に、まだの請求をまとめた（まだの分だけを聞く） ──
        'bank-target': [195000, 183000, 183000, 12000], // 確定 5,000 で引いた B に、まだの A 12,000
        'many-target': [106014, 96014, 96014, 10000], // 30 件（93,986）を引いた B に、まだの A 10,000
        'many-source': [106014, 96014, 96014, 10000],
        // 93,986 を、実際の 94,486 で引いた。同じく聞く（105,514 − 93,986 − 10,000。2026-12-28 まで [105514, 95514, 95514, 10000]）
        'many-pure': [105514, 1528, 1528, 10000, 93986],
        'closing': [188000, 157000, 157000, 9000, 31000], // 引いた 12,000 と、まだの 40,000。締め日が変わって、9,000 は前の月の請求になる
        // ── 名前の使い回し・入れ替え ──
        'reuse': [188000, 181000, 181000, 7000], // 楽天 12,000 を引いて「楽天（旧）」に。新しい楽天に 7,000
        'swap': [188000, 181000, 181000, 7000], // A（12,000 引いた）と B（7,000 まだ）を入れ替えた
      },
      'v1b': {
        'bank-source': [188000, 173000, 173000, 15000], // 引いた A 12,000 に、確定 15,000 の来ている（まだの）B
        'bank-source-skip': [200000, 185000, 185000, 15000],
        'bank-into': [188000, 173000, 173000, 15000],
        'big-target': [-114886, -124886, -124886, 10000], // 60 件（314,886）
        'big-source': [-114886, -124886, -124886, 10000],
        'debit-三菱デビット': [196000, 196000, 196000], // デビット 3,000 と ATM 1,000
        // 名前から「デビット」が消えた: 引いてあった 3,000 を残高に戻し、1 月の請求で 1 回だけ引く（gpt_migration_test の rename と同じ決まり。
        // ⚠️ 開いただけで、いまの残高の表示が変わるのは、これだけ。支払い方をデビットに直せば 196,000 に戻る＝settled_marks_test）
        'debit-UFJ': [199000, 199000, 196000],
        'debit-after': [194000, 194000, 194000],
        'inst': [191000, 191000, 187000], // 5,000 ＋ 分割 4,000 を引いた。来月も 4,000
        'inst-merge': [191000, 184000, 180000, 7000],
        'sub-rename': [188000, 186500, 185000, 1500], // 定期 1,500 は、引いた 12,000 に入っていない（v1 の sub-true と同じ）
        'twice-handled': [188000, 188000, 188000],
        'same': [195000, 190000, 190000, 5000], // 同じ日・同じ額の 5,000 が 2 件。引いたのは 1 件
        'late-false': [188000, 188000, 188000],
      },
    };
    Future<Map<String, dynamic>> open(String file, String name) async {
      final e = (jsonDecode(File('test/fixtures/old_names/$file.json').readAsStringSync()) as Map)[name] as Map<String, dynamic>;
      a = await fixedApp(now, prefs: {
        for (final MapEntry(:key, :value) in (e['prefs'] as Map).entries) key as String: value is List ? List<String>.from(value) : value as Object,
      });
      return e;
    }

    for (final MapEntry(key: file, value: cases) in expected.entries) {
      for (final MapEntry(key: name, value: values) in cases.entries) {
        test('$file $name', () async {
          final before = (await open(file, name))['v1'] as List;
          expect([a.effectiveBalance, a.thisMonthBalance, a.nextMonthBalance, ...due()], values);
          expect(a.effectiveBalance, (before.first as int) + (name == 'debit-UFJ' ? 3000 : 0), reason: '開いただけで、残高は変わらない');
          if (name == 'pure-skip') expect(noteOf(values.last), contains('前に処理した記録'));
          if (name == 'sub-true' || name == 'sub-rename') expect(noteOf(values.last), contains('¥12,000 を残高から引いた記録があります'));
          await expectView([values[0], values[1], ...values.skip(3)]);
        });
      }
    }

    // ⚠️ ここは、記録だけでは分からない。「引いた B に、まだの A をまとめた」も「見込みと違う額で引いた」も、残っている記録は同じ
    //   （まとめ先の印・引いた額・いまの中身）。済みにすると、引かれていない請求が黙って消えるので、知らせて聞く（docs §10-4）
    for (final (file, name, values, note) in [
      ('v1', 'actual-less-true', [189000, 188000, 188000, 1000], '¥11,000'), // 8,000 + 3,000 + 1,000 を、11,000 で引いた
      ('v1', 'bank-alias', [189000, 188000, 188000, 1000], '¥11,000'),
      ('v1b', 'late-true', [188000, 185000, 185000, 3000], '¥12,000'), // 12,000 を引いたあとで、3,000 の利用が届いた
      ('v1', 'skip-target', [200000, 183000, 183000, 17000], 'そのまま'), // 「残高はそのまま」で済ませた B 5,000 と、まだの A 12,000。額の記録が無い
    ]) {
      test('$file $name: 決められないので、前に処理した記録があると知らせて聞く', () async {
        await open(file, name);
        expect([a.effectiveBalance, a.thisMonthBalance, a.nextMonthBalance, ...due()], values);
        expect(noteOf(values.last), contains(note));
        skip(values.last); // 「残高はそのまま」で答えれば、もう聞かない
        await expectView([values[0], values[0]]);
      });
    }

    test('前の版の記録では同じ形になる: 引いた B 11,000 に、まだの A 1,000 をまとめた → 1,000 を聞く', () async {
      buy('B', 8000);
      buy('B', 3000);
      buy('A', 1000);
      draw(11000);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'), noted: false);
      await expectView([189000, 188000, 1000]);
    });
    for (final into in ['引いた方に', 'まだの方に']) {
      for (final count in [20, 25, 30, 40]) {
        test('明細 $count 件を引いて、まだの 10,000 と、$intoまとめた', () async {
          var sum = 0;
          for (var i = 0; i < count; i++) {
            final amount = 1234 + (i * 35711) % 9973;
            sum += amount;
            buy('B', amount, nov(1 + i % 28));
          }
          buy('A', 10000);
          draw(sum);
          await throughVersion1((m) => into == '引いた方に' ? renameInVersion1(m, 'A', 'B') : renameInVersion1(m, 'B', 'A'), noted: false);
          await expectView([200000 - sum, 190000 - sum, 10000]);
        });
      }
    }
    test('返金のある請求（8,000 − 3,500 を引いた）に、まだの 6,100 をまとめた', () async {
      buy('B', 8000);
      buy('B', 1200);
      a.addPayment(cardName: 'B', amount: -4700, date: nov(9));
      buy('A', 6100);
      draw(4500);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'B'), noted: false);
      await expectView([195500, 189400, 6100]);
    });
  });

  // 💡 控えの無いデータで、つなぎ方の条件を 1 つずつ確かめる（どれも、その条件を外すと落ちる）
  group('控えが無い: 引いた額・残っている記録からつなぐ', () {
    late Map<String, dynamic> v1;
    Future<void> inVersion1(void Function() change) async {
      await throughVersion1((m) {
        v1 = m;
        change();
      }, noted: false);
    }

    void handle(String id, int? amount) => handleInVersion1(v1, id, amount);
    void rename(String from, String to) => renameInVersion1(v1, from, to);
    void addRow(String card, int amount, DateTime date, PaymentSource source, {String mail = ''}) => (v1['payments'] as List).add({
          'id': 'row-$card-$amount-$mail', 'cardName': card, 'amount': amount, 'paymentDate': date.toIso8601String(), 'paid': false, //
          'source': source.index, 'sourceId': mail, 'note': '', 'infoOnly': false,
        });

    test('本人が選んだ請求の月も、新しい名前のカードのもの', () async {
      // 1/4 の確定 6,000 を「12 月の請求」と答えてある（設定の引落日とは違う日なので、日付だけでは決まらない）
      now = DateTime(2027, 1, 5, 10);
      buy('A', 6000);
      await inVersion1(() {
        addRow('A', 6000, DateTime(2027, 1, 4), PaymentSource.bank);
        (v1['bankBillMonths'] as Map)['A|6000|2027-01-04T00:00:00.000|3'] = '2026-12';
        rename('A', 'C');
      });
      expect(a.store.state.bankBillMonths, {'C|6000|2027-01-04T00:00:00.000|3': '2026-12'});
      await expectView([200000, 194000, 6000]);
    });
    // 端末の保存には、以前の版の知らない項目がそのまま残る（まだ控えを書かなかった、開発中の版の項目も）
    group('以前の版の知らない項目が残っている', () {
      Future<void> onDevice(void Function() change) async {
        final now0 = a.store.state, s = HouseholdState();
        v1 = asOnlyVersion(1, toVersion1(jsonDecode(a.exportJson()) as Map<String, dynamic>));
        change();
        HouseholdCodec.readExport(s, v1);
        s.chargeLinks.addAll(now0.chargeLinks);
        s.settledAt.addAll(now0.settledAt);
        s.cardTypes.addAll(now0.cardTypes);
        s.rowTraces.addAll(now0.rowTraces);
        a = await fixedApp(now, prefs: withoutCopies(HouseholdCodec.toStorage(s.view())));
      }

      test('請求の中身の行き先: 引いた請求の行き先も、新しい名前のカードに', () async {
        buy('A', 8000);
        buy('A', 4000, nov(25));
        draw(12000);
        a.setCardClosingDay('A', 20); // 25 日の 4,000 は 1 月の請求の期間に変わるが、もう引いてある
        expect(view(), [188000, 188000]);
        await onDevice(() => rename('A', 'C'));
        expect(a.nextMonthBalance, 188000);
        await expectView([188000, 188000]);
      });
      test('カードの支払い方', () async {
        a.cardRepository.setCardType('A', CardType.debit);
        buy('A', 3000, DateTime(2026, 12, 5));
        final before = view();
        await onDevice(() => rename('A', 'C'));
        expect(a.store.state.cardTypes, {'C': CardType.debit});
        await expectView(before);
      });
      test('メールがなくなった明細の覚え書き: 戻ってきたら、新しい名前のカードのもの', () async {
        mails([('A', 8000, nov(5), PaymentSource.usage, 'm')]);
        mails([]);
        await onDevice(() => rename('A', 'C'));
        expect([for (final text in a.store.state.rowTraces.values) parseRowTrace(text)?.row?.cardName], ['C']);
        mails([('A', 8000, nov(5), PaymentSource.usage, 'm')]);
        expect(a.payments.single.cardName, 'C');
        await expectView([200000, 192000, 8000]);
      });
      test('どこで数えたか: デビットで処理した定期の利用のメールが、あとで届いても、もう一度引かない', () async {
        a.cardRepository.setCardType('A', CardType.debit);
        a.addSubscription(title: '動画', amount: 1500, payDay: 27, method: 'A', startMonth: DateTime(2026, 12));
        draw(1500);
        expect(view(), [198500, 198500]);
        await onDevice(() => rename('A', 'C'));
        expect(view(), [198500, 198500]);
        mails([('C', 1500, DateTime(2026, 12, 28), PaymentSource.usage, 'u')]);
        await expectView([198500, 198500]);
      });
    });
    test('ゴミ箱の明細も、新しい名前のカードに戻る', () async {
      buy('A', 8000);
      a.removePayment(a.payments.single.id);
      await inVersion1(() => rename('A', 'C'));
      a.restorePayment(a.trashedPayments.single.id);
      expect(a.payments.single.cardName, 'C');
      await expectView([200000, 192000, 8000]);
    });
    test('デビットのカードを、請求のあるカードにまとめた: まとめ先はクレジットのまま', () async {
      buy('A', 8000);
      buy('デビット', 3000, DateTime(2026, 12, 5));
      await inVersion1(() => rename('デビット', 'A'));
      expect(due(), [8000]);
      expect(a.thisMonthBalance, a.effectiveBalance - 8000);
    });
    test('メールの ID の無い確定 5,000 も、引いたまま', () async {
      await inVersion1(() {
        addRow('A', 5000, dec10, PaymentSource.bank);
        handle('bank:A|5000|2026-12-10T00:00:00.000|3', 5000);
        rename('A', 'C');
      });
      await expectView([195000, 195000]);
    });
    // 💡 「残高はそのまま」の印には額が無いので、いまの中身を確かめたものだとは言えない（2026-12-28。R3。それまでは済んだことにしていた）
    test('前の名前を使い回した: 「残高はそのまま」の印だけでは、前のカードの請求が済んだとは言えないので、知らせて聞く', () async {
      buy('A', 8000);
      await inVersion1(() {
        handle('card:A:2026-12', null);
        rename('A', 'C');
        (v1['cardPaymentDays'] as Map)['A'] = 10;
        addRow('A', 700, DateTime(2026, 12, 20), PaymentSource.manual);
      });
      expect(noteOf(8000), contains('前に処理した記録'));
      await expectView([200000, 192000, 8000]);
    });
    test('前の名前を使い回した: 前のカードに請求が無ければ、印はいまのカードのもの', () async {
      await inVersion1(() {
        rename('A', 'C');
        (v1['cardPaymentDays'] as Map)['A'] = 10;
        addRow('A', 7000, nov(20), PaymentSource.manual);
        handle('card:A:2026-12', null);
      });
      await expectView([200000, 200000]);
    });
    test('前の名前を使い回した: どちらの請求の印か決められなければ、両方を、知らせて聞く', () async {
      buy('A', 8000);
      await inVersion1(() {
        rename('A', 'C');
        (v1['cardPaymentDays'] as Map)['A'] = 10;
        addRow('A', 7000, nov(20), PaymentSource.manual);
        handle('card:A:2026-12', null);
      });
      await expectView([200000, 185000, 7000, 8000]);
      expect(noteOf(7000), contains('そのまま'));
      expect(noteOf(8000), contains('そのまま'));
    });
    test('見込み 12,000 で引いたあとで、同じ額の確定が届いた: もう一度聞かない', () async {
      buy('A', 8000);
      buy('A', 4000);
      await inVersion1(() {
        handle('card:A:2026-12', 12000);
        addRow('A', 12000, dec10, PaymentSource.bank, mail: 'k');
        rename('A', 'C');
      });
      await expectView([188000, 188000]);
    });
    // 💡 確定より 2,000 多い中身は、割引・手数料のずれでは説明できない（2026-12-28。R2・R3。それまでは済んだことにしていた）
    test('確定 15,000 を引いた請求の中身が 17,000（12,000 と 5,000）: 入りきらない 5,000 を、知らせて聞く', () async {
      buy('A', 12000);
      buy('A', 5000);
      await inVersion1(() {
        addRow('A', 15000, dec10, PaymentSource.bank, mail: 'k');
        handle('bank:k', 15000);
        rename('A', 'C');
      });
      expect(noteOf(5000), contains('¥15,000 を残高から引いた記録があります'));
      await expectView([185000, 180000, 5000]);
    });
    test('引いた 2 枚（8,100 + 3,900 と 5,300）と、まだの 7,777 をまとめた: 7,777 だけを聞く', () async {
      a.setCardPaymentDay('D', 10);
      buy('A', 8100);
      buy('A', 3900);
      buy('B', 5300);
      buy('D', 7777);
      await inVersion1(() {
        handle('card:A:2026-12', 12000);
        handle('card:B:2026-12', 5300);
        rename('A', 'B');
        rename('D', 'B');
      });
      await expectView([182700, 174923, 7777]);
    });
    test('引いた A（8,100 + 3,900）と、「残高はそのまま」の B 5,300 をまとめた: どちらも聞かない', () async {
      buy('A', 8100);
      buy('A', 3900);
      buy('B', 5300);
      await inVersion1(() {
        handle('card:A:2026-12', 12000);
        handle('card:B:2026-12', null);
        rename('A', 'B');
      });
      await expectView([188000, 188000]);
      a.undoBalanceEntry(a.balanceHistory.firstWhere((e) => e.amount == 12000).id); // 引いた方だけを取り消すと、その 12,000 だけを聞く
      await expectView([200000, 188000, 12000]);
    });
    test('まだの確定 15,000 には、前に処理した記録があると知らせる', () async {
      buy('A', 8000);
      buy('A', 4000);
      await inVersion1(() {
        handle('card:A:2026-12', 12000);
        addRow('B', 15000, dec10, PaymentSource.bank, mail: 'k');
        rename('A', 'B');
      });
      await expectView([188000, 173000, 15000]);
      expect(noteOf(15000), contains('¥12,000'));
    });
    test('残高を入力した日より前の引き落としを「残高はそのまま」にしてあれば、聞かない', () async {
      buy('A', 8000, DateTime(2026, 10, 5));
      buy('A', 4000, DateTime(2026, 10, 6));
      await inVersion1(() {
        handle('card:A:2026-11', null);
        rename('A', 'C');
      });
      await expectView([200000, 200000]);
    });
    test('前の名前を使い終えてからの「残高はそのまま」は、まとめたのではないので聞かない', () async {
      buy('A', 3000, DateTime(2026, 10, 5));
      buy('A', 8000);
      buy('A', 4000);
      await inVersion1(() {
        handle('card:A:2026-11', null);
        rename('A', 'C');
        handle('card:C:2026-12', null);
      });
      await expectView([200000, 200000]);
    });
    test('前の名前を使い終えてから、見込み 12,000 を 11,100 で引いた: まとめたのではないので聞かない', () async {
      buy('A', 3000, DateTime(2026, 10, 5));
      buy('A', 8000);
      buy('A', 3000);
      buy('A', 1000);
      await inVersion1(() {
        handle('card:A:2026-11', null);
        rename('A', 'C');
        handle('card:C:2026-12', 11100);
      });
      await expectView([188900, 188900]);
    });
    test('2 枚を同じ頃に使っていたなら、毎月同じように余っていても、まとめた B の分とみなして聞く', () async {
      for (final m in [7, 8, 9, 10, 11]) {
        buy('A', 8000, DateTime(2026, m, 5));
        buy('A', 4000, DateTime(2026, m, 6));
        buy('B', 1000, DateTime(2026, m, 7));
      }
      await inVersion1(() {
        handle('card:B:2026-08', null);
        for (final m in ['08', '09', '10', '11']) {
          handle('card:A:2026-$m', null);
        }
        handle('card:A:2026-12', 12000);
        // 前の月の額（残高は、そのあとで入力した）
        for (final m in ['09', '10', '11']) {
          (v1['balanceHistory'] as List).add(drawOfVersion1('card:A:2026-$m', 12000, 200000)..['at'] = '2026-$m-10T10:00:00.000');
        }
        rename('A', 'B');
      });
      await expectView([188000, 187000, 1000, 1000]); // 11/10 と 12/10 の B。見込みに入るのは、残高を入力したあとの 12/10 だけ
    });
  });

  group('控えがある: 名前を変える前に戻して、いまの版の手順で変え直す', () {
    test('F1 名前を使い回したあと（B→C、A→B）、以前の版で利用が 1 通届いた: ほかのカードのものにしない', () async {
      mails([('A', 12000, nov(5), PaymentSource.usage, 'm1'), ('B', 5000, nov(6), PaymentSource.usage, 'm2')]);
      draw(5000); // いまの B（あとの C）
      a.renameOrMergeCard('B', 'C');
      a.renameOrMergeCard('A', 'B');
      expect(view(), [195000, 183000, 12000]);
      await throughVersion1((m) => m['payments'] = [
            ...m['payments'] as List,
            <String, dynamic>{...(m['payments'] as List).first as Map, 'id': 'x', 'sourceId': 'm3', 'amount': 700, 'cardName': 'B'},
          ]);
      expect({for (final p in a.payments) '${p.sourceId} ${p.cardName}'}, {'m1 B', 'm2 C', 'm3 B'});
      await expectView([195000, 182300, 12700]); // 195,000 − 12,000 − 700
    });

    // F2: 請求が 2 件（#2）に分かれたカードの名前を変えると、1 件に混ざって、まだの分が消えていた
    test('F2 引いた 5,000 と、まだの確定 9,000・4,000', () async {
      buy('A', 5000);
      draw(5000);
      mails([('B', 9000, dec10, PaymentSource.bank, 'k1'), ('B', 4000, dec10, PaymentSource.bank, 'k2')]);
      a.renameOrMergeCard('B', 'A');
      expect(view(), [195000, 182000, 4000, 9000]);
      await throughVersion1((m) => renameInVersion1(m, 'A', 'C'));
      await expectView([195000, 182000, 4000, 9000]);
    });
    test('F2 「残高はそのまま」の 5,000 と、まだの確定 9,000', () async {
      buy('A', 5000);
      skip(5000);
      mails([('B', 9000, dec10, PaymentSource.bank, 'k1')]);
      a.renameOrMergeCard('B', 'A');
      await throughVersion1((m) => renameInVersion1(m, 'A', 'C'));
      await expectView([200000, 191000, 9000]);
    });
    test('F2 どちらもまだ: 確定 8,000（中身 8,000）と、見込み 2,000', () async {
      buy('A', 8000);
      buy('B', 2000);
      mails([('A', 8000, dec10, PaymentSource.bank, 'ka')]);
      a.renameOrMergeCard('B', 'A');
      await throughVersion1((m) => renameInVersion1(m, 'A', 'C'));
      await expectView([200000, 190000, 2000, 8000]);
    });

    for (final noted in [false, true]) {
      test('F3 まだの確定 4,000（中身 4,000）の A に、まだの B 3,000 をまとめた。控え $noted', () async {
        buy('A', 4000);
        buy('B', 3000);
        mails([('A', 4000, dec10, PaymentSource.bank, 'ka')]);
        await throughVersion1((m) => renameInVersion1(m, 'B', 'A'), noted: noted);
        await expectView([200000, 193000, 3000, 4000]);
      });
    }

    test('F6 引いた A 12,000 と、まだの B 7,000 の名前を入れ替えた', () async {
      buy('A', 12000);
      buy('B', 7000);
      draw(12000);
      await throughVersion1((m) => [('A', 'X'), ('B', 'A'), ('X', 'B')].forEach((e) => renameInVersion1(m, e.$1, e.$2)));
      expect({for (final p in a.payments) '${p.cardName} ${p.amount}'}, {'B 12000', 'A 7000'});
      expect(a.pendingDraws.single.label, contains('A'));
      await expectView([188000, 181000, 7000]);
    });
    test('F6 引いた A 12,000 の名前を変えて、新しい A に 7,000', () async {
      buy('A', 12000);
      draw(12000);
      await throughVersion1((m) {
        final row = {...(m['payments'] as List).single as Map<String, dynamic>};
        renameInVersion1(m, 'A', 'A（旧）');
        (m['payments'] as List).add({...row, 'id': 'x', 'amount': 7000});
        (m['cardPaymentDays'] as Map)['A'] = 10;
      });
      expect({for (final p in a.payments) '${p.cardName} ${p.amount}'}, {'A（旧） 12000', 'A 7000'});
      expect(a.cardPaymentDays, containsPair('A', 10));
      await expectView([188000, 181000, 7000]);
    });

    // 以前の版の中で処理した請求。印の名前（card:B）は、まとめる前の B だけの請求のことも、まとめたあとの請求のこともある
    group('A 12,000・B 5,000 がまだのデータを、以前の版で A を B にまとめた', () {
      setUp(() {
        buy('A', 12000);
        buy('B', 5000);
      });
      Future<void> handled(int? amount, {bool after = false}) => throughVersion1((m) {
            renameInVersion1(m, 'A', 'B');
            handleInVersion1(m, 'card:B:2026-12', amount);
          });
      test('まとめたあとで、全部の 17,000 を引いた', () async {
        await handled(17000);
        await expectView([183000, 183000]);
      });
      test('まとめたあとで、実際の 17,400 で引いた', () async {
        await handled(17400);
        await expectView([182600, 182600]);
      });
      test('まとめる前に、B の 5,000 だけを引いた', () async {
        await handled(5000);
        await expectView([195000, 183000, 12000]);
      });
      test('まとめる前に、A の 12,000 を引いた', () async {
        await throughVersion1((m) {
          handleInVersion1(m, 'card:A:2026-12', 12000);
          renameInVersion1(m, 'A', 'B');
        });
        await expectView([188000, 183000, 5000]);
      });
      test('「残高はそのまま」: 額の記録が無いので、A の分を、知らせて聞く', () async {
        await handled(null);
        expect(noteOf(12000), isNotEmpty);
        await expectView([200000, 188000, 12000]);
      });
      test('どちらとも言えない額（11,000）: A の分を、知らせて聞く', () async {
        await handled(11000);
        expect(noteOf(12000), contains('¥11,000'));
        await expectView([189000, 177000, 12000]);
      });
    });

    test('引かれ方の違うカードをまとめた（デビット 3,000 を、クレジットの A に）: 使った分は 1 回だけ引く', () async {
      buy('デビット', 3000, DateTime(2026, 12, 5));
      buy('A', 12000);
      expect(view(), [197000, 185000, 12000]);
      await throughVersion1((m) => renameInVersion1(m, 'デビット', 'A'));
      final total = a.nextMonthBalance;
      expect(total, 185000); // 200,000 − 12,000 − 3,000（来月 10 日の請求になる）
      expect(due(), [12000]);
    });
    test('デビットのカードの名前を変えた: デビットのまま', () async {
      buy('デビット', 3000, DateTime(2026, 12, 5));
      a.addWithdrawal(date: DateTime(2026, 12, 20), amount: 1000);
      expect(view(), [196000, 196000]);
      await throughVersion1((m) => renameInVersion1(m, 'デビット', 'UFJ'));
      expect(a.nextMonthBalance, 196000);
      await expectView([196000, 196000]);
    });
  });

  // A は月末締め・10 日払い。11/5 に 8,000・11/25 に 4,000（12/10 に 12,000）。締め日を 20 日にすると、4,000 は次の請求（1/12。1/10 は日曜・1/11 は祝日）
  // 💡 やり直し方の条件を 1 つずつ確かめる（どれも、その条件を外すと落ちる）
  group('控えがある: やり直し方の条件', () {
    List<String> cardsOf() => [for (final p in a.payments) p.cardName]..sort();
    const row = rowOfVersion1;
    void days(Map<String, dynamic> m, String card, {int day = 10, int? closing}) {
      (m['cardPaymentDays'] as Map)[card] = day;
      if (closing != null) (m['cardClosingDays'] as Map)[card] = closing;
    }

    test('引落日の設定の無いカードの、引いた利用のメールが、名前を変えたあとの版で全部なくなり、あとで戻った: もう一度引かない', () async {
      mails([('Z', 12000, nov(5), PaymentSource.usage, 'm')]);
      draw(12000);
      await throughVersion1((m) {
        renameInVersion1(m, 'Z', 'C');
        m['payments'] = [];
      });
      expect(cardsOf(), ['C']);
      expect(view(), [188000, 188000]);
      mails([('Z', 12000, nov(5), PaymentSource.usage, 'm')]);
      expect(cardsOf(), ['C']);
      await expectView([188000, 188000]);
    });
    test('前に A を C に変えて、A を使い回している。以前の版で A の明細がなくなっただけなら、名前は変えていない', () async {
      buy('A', 8000);
      a.renameOrMergeCard('A', 'C');
      a.setCardPaymentDay('A', 10);
      mails([('X', 5000, nov(6), PaymentSource.usage, 'm')]);
      a.renameOrMergeCard('X', 'A');
      draw(5000);
      expect(view(), [195000, 187000, 8000]);
      await throughVersion1((m) => (m['payments'] as List).removeWhere((p) => (p as Map)['cardName'] == 'A'));
      expect(cardsOf(), ['A', 'C']);
      await expectView([195000, 187000, 8000]);
    });
    test('名前を変えたあとで「残高はそのまま」にした請求は、もう聞かない', () async {
      buy('A', 8000);
      buy('A', 4000);
      await throughVersion1((m) {
        renameInVersion1(m, 'A', 'C');
        handleInVersion1(m, 'card:C:2026-12', null);
      });
      await expectView([200000, 200000]);
    });
    test('「残高はそのまま」にしてから名前を変えて、前の名前を使い回した（その月の請求は無い）: 前のカードの印', () async {
      buy('A', 8000);
      await throughVersion1((m) {
        handleInVersion1(m, 'card:A:2026-12', null);
        renameInVersion1(m, 'A', 'C');
        days(m, 'A');
        (m['payments'] as List).add(row('A', 700, DateTime(2026, 12, 20)));
      });
      await expectView([200000, 200000]);
    });
    test('以前の版で作った 20 日締めのカードの 8,000 を、以前の版で引いた: 25 日の 4,000 は、次の請求のまま', () async {
      buy('A', 3000);
      await throughVersion1((m) {
        renameInVersion1(m, 'A', 'C');
        days(m, 'N', closing: 20);
        (m['payments'] as List).addAll([row('N', 8000, nov(5)), row('N', 4000, nov(25))]);
        handleInVersion1(m, 'card:N:2026-12', 8000);
      });
      expect(a.nextMonthBalance, 185000);
      await expectView([192000, 189000, 3000]);
    });
    test('以前の版で A と B を入れ替えた: 削除した明細・分割に移した明細・予算の記録は、もう新しい名前になっている', () async {
      buy('A', 8000);
      buy('B', 5000);
      a.setBudget('A', 30000);
      a.setInterestRate('A', 12.5);
      await a.setCardIcon('A', _icon);
      a.addPayment(cardName: 'A', amount: 12000, date: nov(7));
      a.convertPaymentToInstallment(a.payments.firstWhere((p) => p.amount == 12000).id, 3);
      mails([('A', 1000, nov(8), PaymentSource.usage, 'm')]);
      a.removePayment(a.payments.firstWhere((p) => p.sourceId == 'm').id);
      mails([('A', 1000, nov(8), PaymentSource.usage, 'm'), ('Amazonマスター', 1500, nov(9), PaymentSource.usage, 'amazon#1')]);
      expect(a.moveAmazonPaymentTo(a.payments.firstWhere((p) => p.sourceId == 'amazon#1').id, 'A'), isTrue);
      late List<Object?> records;
      List<Object?> recordsOf(Map<String, dynamic> m) =>
          [m['deletedDupKeys'], m['convertedPaymentKeys'], m['budgets'], m['cardPaymentDays'], m['cardClosingDays'], m['amazonCardOverrides'], //
           m['cardAliases'], m['cardInterestRates'], m['cardIcons']];
      await throughVersion1((m) {
        expect((m['deletedDupKeys'] as List).single, startsWith('A|'));
        expect((m['convertedPaymentKeys'] as List).single, startsWith('A|'));
        renameInVersion1(m, 'A', 'X');
        renameInVersion1(m, 'B', 'A');
        renameInVersion1(m, 'X', 'B');
        records = jsonDecode(jsonEncode(recordsOf(m))) as List;
      });
      expect(records.sublist(5), [{'amazon#1': 'B'}, {'A': 'B', 'B': 'A', 'X': 'B'}, {'B': 12.5}, {'B': _icon}]);
      expect(recordsOf(jsonDecode(a.exportJson()) as Map<String, dynamic>), records);
      expect(cardsOf(), ['A', 'B', 'B']); // 5,000・8,000・付け替えた注文
    });
    test('デビットのカードの名前を、順にずらした（B→C、A→B）: 使ったお金は、1 回だけ引く', () async {
      for (final card in ['A', 'B']) {
        a.cardRepository.setCardType(card, CardType.debit);
      }
      buy('A', 1000, DateTime(2026, 12, 5));
      buy('B', 2000, DateTime(2026, 12, 6));
      expect(view(), [197000, 197000]);
      await throughVersion1((m) {
        renameInVersion1(m, 'B', 'C');
        renameInVersion1(m, 'A', 'B');
      });
      expect(cardsOf(), ['B', 'C']);
      await expectView([197000, 197000]);
    });
  });

  group('控えがある: 以前の版で、締め日・引落日・支払い方を変えた', () {
    void buyBoth() {
      buy('A', 8000);
      buy('A', 4000, nov(25));
    }

    void close(Map<String, dynamic> m, int day) => (m['cardClosingDays'] as Map)['A'] = day;
    const bill = 'card:A:2026-12';

    /// [いまの残高, 今月末, 来月末, 確認待ち…]。開き直しても同じ
    Future<void> expectMonths(List<int> expected) async {
      List<int> months() => [a.effectiveBalance, a.thisMonthBalance, a.nextMonthBalance, ...due()];
      expect(months(), expected);
      final json = a.exportJson();
      a = await fixedApp(now);
      await a.importJson(json);
      expect(months(), expected, reason: '開き直したあと');
    }

    test('引いた 12,000 の 4,000 を、次の請求でもう一度引かない', () async {
      buyBoth();
      draw(12000);
      await throughVersion1((m) => close(m, 20));
      await expectMonths([188000, 188000, 188000]);
      expect(a.cardClosingDays['A'], 20);
    });
    test('引落日も一緒に変えた', () async {
      buyBoth();
      draw(12000);
      await throughVersion1((m) {
        close(m, 20);
        (m['cardPaymentDays'] as Map)['A'] = 5;
      });
      await expectMonths([188000, 188000, 188000]);
      expect(a.cardPaymentDays['A'], 5);
    });
    test('まだの請求は、新しい締め日で計算し直す', () async {
      buyBoth();
      await throughVersion1((m) => close(m, 20));
      await expectMonths([200000, 192000, 188000, 8000]);
    });
    // 💡 引いた請求に入る利用は、前に入っていた請求（1/12）のまま（いまの版で直したときと同じ。bill_links.dart の _keepOthersOut）
    test('20 日締めの 8,000 を引いたあとで、月末締めに直した: 4,000 は 1/12 に引く（以前の版では、引いた請求に入って消える）', () async {
      a.setCardClosingDay('A', 20);
      buyBoth();
      draw(8000);
      await throughVersion1((m) => close(m, 31));
      await expectMonths([192000, 192000, 188000]);
    });
    test('変えたあとで、8,000 を以前の版で引いた', () async {
      buyBoth();
      await throughVersion1((m) {
        close(m, 20);
        handleInVersion1(m, bill, 8000);
      });
      await expectMonths([192000, 192000, 188000]);
    });
    test('変える前に、12,000 を以前の版で引いた', () async {
      buyBoth();
      await throughVersion1((m) {
        handleInVersion1(m, bill, 12000);
        close(m, 20);
      });
      await expectMonths([188000, 188000, 188000]);
    });
    test('「残高はそのまま」で、変える前か後か分からない: 4,000 は次の請求で引く', () async {
      buyBoth();
      await throughVersion1((m) {
        close(m, 20);
        handleInVersion1(m, bill, null);
      });
      await expectMonths([200000, 200000, 196000]);
    });
    test('「残高はそのまま」で、月末締めに直す前か後か分からない: 4,000 は 1/12 に引く', () async {
      a.setCardClosingDay('A', 20);
      buyBoth();
      await throughVersion1((m) {
        close(m, 31);
        handleInVersion1(m, bill, null);
      });
      await expectMonths([200000, 200000, 196000]);
    });
    // 💡 以前の版は、支払い方・カードの値を書き換えるだけ。いまの版は、変える前に「済んだ回」を書き留める（commitment_changes.dart）
    void setMethod(Map<String, dynamic> m, String list, String method) => ((m[list] as List).single as Map)['method'] = method;
    void moveOrder(Map<String, dynamic> m, String card) {
      (m['amazonCardOverrides'] as Map)['amazon#1'] = card;
      (m['payments'] as List).cast<Map>().singleWhere((p) => p['sourceId'] == 'amazon#1')['cardName'] = card;
    }

    test('口座振替で引いた 12 月の定期 1,000 を、カード払いに直した: 1 月の請求でもう一度引かない', () async {
      a.addSubscription(title: '動画', amount: 1000, payDay: 20, startMonth: DateTime(2026, 12));
      draw(1000);
      await throughVersion1((m) => setMethod(m, 'subscriptions', 'A'));
      await expectMonths([199000, 199000, 199000]);
      expect(a.subscriptions.single.method, 'A');
    });
    // 12/20 に返した分（11 月分）は、カード払いなら 12/10 の請求に入る。次の 3,000 は 1/12 の請求で
    test('口座で返したローン 3,000 を、カード払いに直した: 12/10 の請求でもう一度引かない', () async {
      a.addLoan(name: '車', principal: 36000, totalCount: 12, startMonth: nov(1), payDay: 20);
      draw(3000);
      await throughVersion1((m) => setMethod(m, 'loans', 'A'));
      await expectMonths([197000, 197000, 194000]);
      expect(a.loans.single.method, 'A');
    });
    test('A の請求 11,000 で引いたローン 3,000 を、口座から返すように直した: 12/20 の返済として、もう一度聞かない', () async {
      buy('A', 8000);
      a.addLoan(name: '車', principal: 36000, totalCount: 12, startMonth: nov(1), payDay: 20, method: 'A');
      draw(11000);
      await throughVersion1((m) => setMethod(m, 'loans', ''));
      await expectMonths([189000, 189000, 186000]);
    });
    test('ローン 3,000 を A から口座に直して、A の 8,000 だけを引いた: 12/20 の返済は聞く', () async {
      buy('A', 8000);
      a.addLoan(name: '車', principal: 36000, totalCount: 12, startMonth: nov(1), payDay: 20, method: 'A');
      await throughVersion1((m) {
        setMethod(m, 'loans', '');
        handleInVersion1(m, bill, 8000);
      });
      await expectMonths([192000, 189000, 186000, 3000]);
    });
    // ⚠️ 以前の版の見込みには、カード払いの定期が入っていない。引いた 8,000 に、移した定期は入っていない
    test('定期 1,000 を A から B に移して、A の 8,000 だけを引いた: B の 1,000 は聞く', () async {
      buy('A', 8000);
      a.addSubscription(title: '動画', amount: 1000, payDay: 20, method: 'A', startMonth: DateTime(2026, 11));
      await throughVersion1((m) {
        setMethod(m, 'subscriptions', 'B');
        handleInVersion1(m, bill, 8000);
      });
      await expectMonths([192000, 191000, 190000, 1000]);
    });
    test('デビットで引いた Amazon の注文 5,000 を、A に付け替えた: 残高に戻して、1/12 の請求で引く', () async {
      mails([('Amazonマスター', 5000, DateTime(2026, 12, 5, 12), PaymentSource.usage, 'amazon#1')]);
      expect(a.moveAmazonPaymentTo(a.payments.single.id, '三菱UFJデビット'), isTrue);
      expect(a.effectiveBalance, 195000);
      await throughVersion1((m) => moveOrder(m, 'A'));
      await expectMonths([200000, 200000, 195000]);
    });
    // 💡 付け替えた注文は、付け替え先の請求で聞く（いまの版で付け替えたときと同じ）。8,000 は、名前を変えただけなので聞かない
    test('A の名前を変えて、A で数えていた Amazon の注文 4,000 だけを B に付け替えた', () async {
      buy('A', 8000);
      mails([('Amazonマスター', 4000, nov(6), PaymentSource.usage, 'amazon#1')]);
      expect(a.moveAmazonPaymentTo(a.payments.singleWhere((p) => p.amount == 4000).id, 'A'), isTrue);
      draw(12000);
      await throughVersion1((m) {
        renameInVersion1(m, 'A', 'C');
        moveOrder(m, 'B');
      });
      await expectMonths([188000, 184000, 184000, 4000]);
    });
    test('名前と締め日を変えた', () async {
      buyBoth();
      draw(12000);
      await throughVersion1((m) {
        renameInVersion1(m, 'A', 'C');
        (m['cardClosingDays'] as Map)['C'] = 20;
      });
      await expectMonths([188000, 188000, 188000]);
      expect(a.cardClosingDays, {'C': 20});
    });
    test('カードの一覧から外した', () async {
      a.setCardClosingDay('A', 20);
      buyBoth();
      draw(8000);
      await throughVersion1((m) {
        (m['cardPaymentDays'] as Map).remove('A');
        (m['cardClosingDays'] as Map).remove('A');
      });
      expect([a.cardPaymentDays.containsKey('A'), a.cardClosingDays.containsKey('A')], [false, false]);
      await expectMonths([192000, 192000, 188000]); // 引落日の設定が無いカードは、請求の月の末に落ちるとみなす
    });
  });
}
