@Timeout(Duration(minutes: 5))
library;

// 💡 カードの名前を変える・まとめる操作を、2 枚の請求の状態（まだ・見込みで引いた・確定が来た・確定で引いた…）の総当たりで確かめる。
//   まとめても、残高・4 か月先の月末・確認待ちの合計は変わらない（先に処理してもらうと断られたときは、何も変えない）。
//   変わってよいのは、2 枚の合計として届いた確定があって、もう 1 枚がまだのとき（まとめると、同じ 1 件だと分かる）だけ。
//   ⚠️ 2026-12-27: 三井住友の確定（まだ）と、見込みで先に引いた Amazonマスターをまとめると、確定が引かれないまま消えた。三井住友の確定が
//     来ている月に、まだの請求のあるカードを Amazonマスターにまとめても、まだの分が消えた（どちらも、手で選んだ例・乱数では見つからなかった）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/models/models.dart';

import 'support/household_harness.dart';
import 'support/test_app.dart';

enum _State {
  open('まだ', 0),
  drawn('見込みで引いた', 0),
  confirmed('確定（まだ）', 1),
  confirmedDrawn('確定で引いた', 1),
  drawnThenConfirmed('見込みで引いたあと、確定', 1),
  confirmedOff('137 円多い確定（まだ）', 1),
  both('2 枚の合計の確定（まだ）', 2),
  bothDrawn('2 枚の合計の確定で引いた', 2),
  bothOff('2 枚の合計より 137 円多い確定（まだ）', 2),
  bothOffDrawn('2 枚の合計より 137 円多い確定で引いた', 2);

  const _State(this.label, this.confirms);
  final String label;
  final int confirms; // 確定に入っている枚数

  bool get isTotal => confirms == 2;
}

typedef _Card = ({String name, int amount, _State state});

/// 12/1 に残高 200,000 を入力し、12/29 に見る。どのカードも月末締め・翌月 10 日払いで、11 月の利用が 1 件ずつ
Future<HouseholdHarness> _household(List<_Card> cards, {(String name, int amount, bool isDrawn)? third}) async {
  var now = DateTime(2026, 12, 1, 9);
  final a = await clockApp(() => now);
  a.updateBalance(200000);
  now = DateTime(2026, 12, 29, 10);
  a.store.debugBumpRevision();
  void draw(int amount) {
    final d = a.pendingDraws.where((d) => d.amount == amount).firstOrNull; // 三井住友の確定に入っている Amazonマスターは、出ない
    if (d != null) a.applyDraw(d.id, amount);
  }

  void buy(String card, int amount) {
    a.setCardPaymentDay(card, 10);
    a.addPayment(cardName: card, amount: amount, date: DateTime(2026, 11, 13));
  }

  if (third != null) {
    buy(third.$1, third.$2);
    if (third.$3) draw(third.$2);
  }
  for (final c in cards) {
    buy(c.name, c.amount);
  }
  final total = cards.fold(0, (sum, c) => sum + c.amount);
  final mails = <({String cardName, int amount, DateTime date, PaymentSource source, String sourceId, String note})>[];
  for (final c in cards) {
    if (c.state == _State.drawn || c.state == _State.drawnThenConfirmed) draw(c.amount);
    if (c.state.confirms == 0) continue;
    final amount = (c.state.isTotal ? total : c.amount) +
        (const {_State.confirmedOff, _State.bothOff, _State.bothOffDrawn}.contains(c.state) ? 137 : 0);
    mails.add((cardName: c.name, amount: amount, date: DateTime(2026, 12, 10), source: PaymentSource.bank, sourceId: 'k-${c.name}', note: ''));
    a.reconcilePayments(mails, since: DateTime(2026, 10));
    if (const {_State.confirmedDrawn, _State.bothDrawn, _State.bothOffDrawn}.contains(c.state)) draw(amount);
  }
  return a;
}

// いまの残高・4 か月先の月末・確認待ちの合計
List<int> _view(HouseholdHarness a) =>
    [a.effectiveBalance, a.forecastMonths(count: 4).last.end, a.pendingDraws.fold(0, (sum, d) => sum + d.amount)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const smbc = '三井OLIVE', amazon = 'Amazonマスター';

  for (final (x, y) in [(smbc, amazon), (smbc, 'A'), (amazon, 'A'), ('A', 'B')]) {
    test('$x と $y を、2 枚の状態の総当たりでまとめる', () async {
      for (final sx in _State.values) {
        for (final sy in _State.values) {
          for (final isReversed in [false, true]) {
            for (final into in [x, y]) {
              final cx = (name: x, amount: 11505, state: sx), cy = (name: y, amount: 4401, state: sy);
              final a = await _household(isReversed ? [cy, cx] : [cx, cy]), before = _view(a);
              final blocked = a.renameOrMergeCard(into == x ? y : x, into);
              // 合計の確定に、もう 1 枚のまだの分が入っていたと分かる
              final included = blocked != null
                  ? 0
                  : sx.isTotal && sy == _State.open && x != smbc
                      ? 4401
                      : sx.isTotal && sy == _State.open && y != amazon
                          ? 4401 // 三井住友の確定に Amazonマスターの分が入っているのは、まとめる前から分かっている
                          : sy.isTotal && sx == _State.open
                              ? 11505
                              : 0;
              expect(_view(a), [before[0], before[1] + included, before[2] - included],
                  reason: '$x ${sx.label}・$y ${sy.label}${isReversed ? '（$y が先）' : ''} → $into');
            }
          }
        }
      }
    });
  }

  for (final (x, y) in [(smbc, amazon), (smbc, 'A'), (amazon, 'A')]) {
    test('$x と $y があるとき、1 枚の名前を変える・3 枚目とまとめる', () async {
      for (final sx in _State.values) {
        for (final sy in _State.values) {
          // 同じ Amazonマスターの分の確定が、両方のカードで届くことはない
          if (x == smbc && y == amazon && sx.isTotal && sy.confirms > 0) continue;
          for (final (from, to) in [(x, 'N'), (y, 'N'), for (final c in [x, y]) ...[(c, 'まだ'), ('まだ', c), (c, '済み'), ('済み', c)]]) {
            final third = [from, to].contains('まだ') ? ('まだ', 703, false) : ([from, to].contains('済み') ? ('済み', 705, true) : null);
            final a = await _household([(name: x, amount: 11505, state: sx), (name: y, amount: 4401, state: sy)], third: third), before = _view(a);
            a.renameOrMergeCard(from, to);
            expect(_view(a), before, reason: '$x ${sx.label}・$y ${sy.label}: $from → $to');
          }
        }
      }
    });
  }
}
