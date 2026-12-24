// 💡 カードと明細の Repository（Phase 4-6c。AppState の同じ名前のメソッドの本文を移した）。
//   家計データは Store の取引（transact）の中でだけ変える。保存するかどうかは以前と同じ（shift_repository_local.dart の冒頭）。
import '../../domain/gmail/reconcile.dart';
import '../../domain/forecast/forecast.dart';
import '../../domain/household/bill_links.dart';
import '../../domain/household/commitment_changes.dart';
import '../../domain/household/debit_ledger.dart';
import '../../domain/household/household_calc.dart';
import '../../domain/household/keys.dart';
import '../../domain/models/models.dart';
import '../../domain/pending/draw_ids.dart';
import '../../domain/repositories/card_repository.dart';
import '../../domain/rules/bill_link.dart';
import '../../domain/rules/billing_rules.dart';
import '../../domain/rules/card_type.dart';
import '../../domain/rules/date_keys.dart';
import '../stores/household_store.dart';

class CardRepositoryLocal implements CardRepository {
  /// [_newId]: 明細の ID の採番（HouseholdSession.newId。時計と無関係に一意）
  CardRepositoryLocal(this._store, this._newId);

  final HouseholdStore _store;
  final String Function() _newId;

  @override
  void addPayment({
    required String cardName,
    required int amount,
    required DateTime date,
    PaymentSource source = PaymentSource.manual,
    String note = '',
  }) =>
      _store.transact('明細を追加', (tx) {
        tx.data.payments.add(Payment(
            id: _newId(), cardName: cardName, amount: amount, paymentDate: date, source: source, note: note.trim()));
      });

  @override
  void togglePaid(String id) => _store.transact('支払い済みを切り替え', (tx) {
        // ⚠️ 画面に出した後で取り込み直し・削除で消えた明細なら何もしない（以前は firstWhere で例外になった）
        final i = tx.data.payments.indexWhere((e) => e.id == id);
        if (i < 0) return tx.unchanged();
        tx.data.payments[i] = tx.data.payments[i].copyWith(paid: !tx.data.payments[i].paid);
      });

  // 削除＝ゴミ箱へ退避＋墓石を記録（更新で復活しない）。
  @override
  void removePayment(String id) => _store.transact('明細を削除', (tx) {
        final s = tx.data;
        final idx = s.payments.indexWhere((e) => e.id == id);
        if (idx < 0) return tx.unchanged();
        final p = s.payments[idx];
        s.trashedPayments.insert(0, p); // 新しい削除を先頭に
        if (p.sourceId.isNotEmpty) s.deletedSourceIds.add(p.sourceId);
        s.deletedDupKeys.add(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));
        final rules = BillingRules(s.view());
        settleGoneRows(s, rules, [p], rules.isInHandledBill); // デビットの利用を消すと、残高に戻る
        changeRows(s, _store.clock(), () => s.payments.removeAt(idx));
      });

  // ゴミ箱から復元（墓石も解除し、再び更新対象に戻す）。
  @override
  void restorePayment(String id) => _store.transact('明細を戻す', (tx) {
        final s = tx.data;
        final idx = s.trashedPayments.indexWhere((e) => e.id == id);
        if (idx < 0) return tx.unchanged();
        final p = s.trashedPayments.removeAt(idx);
        s.deletedSourceIds.remove(p.sourceId);
        s.deletedDupKeys.remove(paymentDupKey(p.cardName, p.amount, p.paymentDate, p.source));
        s.payments.add(p);
        settleGoneInDebitLedger(s.foldedDebitKeys, gone: const [], left: s.payments); // 引いたままにしてある利用なら、もう一度は引かない
      });

  @override
  void deleteFromTrash(String id) =>
      _store.transact('ゴミ箱から削除', (tx) => tx.data.trashedPayments.removeWhere((e) => e.id == id));

  @override
  void emptyTrash() => _store.transact('ゴミ箱を空にする', (tx) => tx.data.trashedPayments.clear());

  @override
  void setPaymentNote(String paymentId, String note) => _store.transact('明細のメモ', (tx) {
        final s = tx.data;
        final i = s.payments.indexWhere((p) => p.id == paymentId);
        if (i < 0) return tx.unchanged();
        final p = s.payments[i] = s.payments[i].copyWith(note: note.trim());
        if (p.sourceId.isNotEmpty) {
          if (p.note.isEmpty) {
            s.paymentNotes.remove(p.sourceId);
          } else {
            s.paymentNotes[p.sourceId] = p.note;
          }
        }
      });

  // 💡 Amazonの明細を「実際に使ったカード」へ付け替える。
  //   すでに同じ日・同じ金額の明細がそのカードにあるなら、二重になるので付け替えない。
  @override
  bool moveAmazonPaymentTo(String paymentId, String cardName) => _store.transact('Amazon の明細を付け替え', (tx) {
        final s = tx.data;
        final i = s.payments.indexWhere((e) => e.id == paymentId);
        if (i < 0) {
          tx.unchanged();
          return false;
        }
        final p = s.payments[i];
        if (!isAmazonSourceId(p.sourceId)) {
          tx.unchanged();
          return false;
        }
        if (realChargeLike(s.payments, cardName, p.paymentDate, p.amount, exceptId: p.id) != null) {
          // カード会社の通知で既に計上済み。付け替えを取り消して情報のみに戻す。
          s.amazonCardOverrides.remove(p.sourceId);
          s.payments[i] = p.copyWith(cardName: BillingRules(s.view()).resolveCardName(kAmazonDefaultCard), infoOnly: true);
          return false;
        }
        changeUsageCard(s, _store.clock(), p, () {
          s.amazonCardOverrides[p.sourceId] = cardName;
          s.payments[i] = p.copyWith(cardName: cardName, infoOnly: false);
        });
        return true;
      });

  @override
  void setBankBillMonth(Payment p, DateTime? billMonth) => _store.transact('請求の月を選ぶ', (tx) {
        final s = tx.data;
        final key = BillingRules(s.view()).billRecordKey(p);
        changeRows(s, _store.clock(), () {
          if (billMonth == null) {
            s.bankBillMonths.remove(key);
          } else {
            s.bankBillMonths[key] = monthKey(billMonth);
          }
        });
      });

  // ⚠️ カード名は明細・分割・定期・ローン・予算・重複防止キーに「文字列として」散らばっている。1か所でも取りこぼすと、
  //   金額が予想から消えたり、削除した明細が次の取り込みで復活したりする（test/card_alias_test.dart で全部の行き先を固定している）。
  @override
  UnsettledBill? renameOrMergeCard(String from, String to) {
    final target = to.trim();
    return _store.transact('カード名を変更', (tx) {
      if (from == target || from.trim().isEmpty || target.isEmpty) {
        tx.unchanged();
        return null;
      }
      final s = tx.data;
      if (_unsettledBeside(s, from, target) ?? _unsettledBeside(s, target, from) case final blocked?) {
        tx.unchanged();
        return blocked;
      }

      // 💡 引き落とし日・締め日を引き継ぐのと、もう処理した請求を動かさないのは mergeCardBills
      mergeCardBills(s, _store.clock(), from, target, (newId) => _renameEverywhere(s, from, target, newId));
      return null;
    });
  }

  static void _renameEverywhere(HouseholdState s, String from, String target, String Function(String drawId) newId) {
    // 次の取り込みで同じ名前が来ても、まとめ先に寄せる
    s.cardAliases[from] = target;
    // 前にまとめた名前が from を指していたら、その行き先も付け替える
    for (final k in s.cardAliases.keys.toList()) {
      if (s.cardAliases[k] == from) s.cardAliases[k] = target;
    }

    String renamed(String name) => name == from ? target : name;
    List<Payment> moved(List<Payment> list) => [for (final p in list) p.cardName == from ? p.copyWith(cardName: target) : p];
    s.payments = moved(s.payments);
    // ⚠️ ゴミ箱の中も。張り替えないと、戻したときに削除の記録（カード名が入る）が外れず、次の取り込みでまた消える
    s.trashedPayments = moved(s.trashedPayments);
    s.installments = [for (final i in s.installments) i.cardName == from ? i.copyWith(cardName: target) : i];
    s.subscriptions = [for (final sub in s.subscriptions) sub.method == from ? sub.copyWith(method: target) : sub];
    // ローンは「カード払い」のときだけカード名を持つ（'' は口座払い）
    s.loans = [
      for (final l in s.loans) l.copyWith(method: renamed(l.method), downPaymentMethod: renamed(l.downPaymentMethod)),
    ];
    // Amazon明細の付け替え先
    for (final k in s.amazonCardOverrides.keys.toList()) {
      if (s.amazonCardOverrides[k] == from) s.amazonCardOverrides[k] = target;
    }
    // 予算はラベル（＝カード名）がキー。両方にあれば足す
    final budget = s.budgets.remove(from);
    if (budget != null) s.budgets[target] = (s.budgets[target] ?? 0) + budget;
    // 分割の金利（まとめ先に設定があればそちらを優先）
    final rate = s.cardInterestRates.remove(from);
    if (rate != null) s.cardInterestRates.putIfAbsent(target, () => rate);
    // ⚠️ 重複防止キーはカード名を含む（paymentDupKey）。張り替えないと、
    //   削除した明細が復活し、分割へ移した明細がカードに戻る。
    _renameInDupKeys(s.deletedDupKeys, from, target);
    _renameInDupKeys(s.convertedPaymentKeys, from, target);
    renameInDebitLedger(s.foldedDebitKeys, from, target);
    for (final MapEntry(:key, :value) in s.settledAt.entries.toList()) {
      final due = parseDebitDue(value);
      if (due == null) {
        s.settledAt[key] = newId(value); // 請求で数えたもの
      } else if (due.card == from) {
        s.settledAt[key] = debitDueText((card: target, amount: due.amount, date: due.date));
      }
    }
    for (final k in [for (final k in s.bankBillMonths.keys) if (k.startsWith('$from|')) k]) {
      s.bankBillMonths['$target|${k.substring(from.length + 1)}'] = s.bankBillMonths.remove(k)!;
    }
    // 💡 処理済みの請求と、その取り消しに使う履歴の行。⚠️ 張り替えないと、引いた請求が新しい名前で
    //   もう一度確認待ちに出る（押すと二重に引く。2026-12-24）
    final handled = {for (final id in s.handledDrawIds) newId(id)};
    s.handledDrawIds
      ..clear()
      ..addAll(handled);
    s.balanceHistory = [
      for (final e in s.balanceHistory)
        switch (e.sourceKey) {
          final key? when newId(key) != key => e.withSourceKey(newId(key)),
          _ => e,
        },
    ];

    // 自分の画像: まとめ先に画像が無ければ持って行く（まとめ先の画像があればそれを使う）
    final icon = s.cardIcons.remove(from);
    if (icon != null) s.cardIcons.putIfAbsent(target, () => icon);

    // 設定側にも残っていたら消す（まとめ先へ寄せる）
    s.cardPaymentDays.remove(from);
    s.cardClosingDays.remove(from);
  }

  // 💡 [card] の見込みの請求のうち、まだ処理していないのに、同じ月の [other] の請求は処理済みのもの。
  //   ⚠️ 処理済みの印は「カード × 請求の月」に 1 つなので、まとめると、処理していない方の分まで処理済みになって消えるか、
  //     処理した方の分がもう一度出る。先にそろえてもらう。
  //   銀行の確定が来ている請求は、確定の額が正本なので、まとめても食い違わない
  UnsettledBill? _unsettledBeside(HouseholdState s, String card, String other) {
    final calc = HouseholdCalc(s.view(), _store.clock());
    bool besideHandled(String id) {
      final renamed = renameCardInDrawId(id, card, other);
      return renamed != id && s.handledDrawIds.contains(renamed);
    }

    for (final d in calc.pending.pendingDraws) {
      if (besideHandled(d.id)) return (card: card, handled: other, date: d.date, amount: d.amount, waiting: true);
    }
    // まだ引き落とし日が来ていない分（確認待ちには出ていない）
    for (final l in linesByDate(calc.forecast.forecastMonths())) {
      if (l.certainty != Certainty.confirmed && besideHandled(l.key)) {
        return (card: card, handled: other, date: l.date, amount: -l.amount, waiting: false);
      }
    }
    return null;
  }

  static void _renameInDupKeys(Set<String> keys, String from, String to) {
    final moved = <String>[];
    keys.removeWhere((k) {
      if (!k.startsWith('$from|')) return false;
      moved.add('$to|${k.substring(from.length + 1)}');
      return true;
    });
    keys.addAll(moved);
  }

  @override
  void setCardPaymentDay(String cardName, int day) =>
      _changeCard('引落日', cardName, (s) => s.cardPaymentDays[cardName] = day.clamp(1, 31));

  @override
  void setCardClosingDay(String cardName, int day) =>
      _changeCard('締め日', cardName, (s) => s.cardClosingDays[cardName] = day.clamp(1, 31));

  // 💡 1 回の取引で変える。⚠️ 締め日と引落日を別々に変えると、途中の設定（新しい締め日と前の引落日）で、処理した請求の中身を決めてしまう
  @override
  bool saveCard(String cardName, {required int closingDay, required int paymentDay, required CardType type}) =>
      _store.transact('カードの設定', (tx) {
        if (!_canSetType(tx.data, cardName, type)) {
          tx.unchanged();
          return false;
        }
        final s = tx.data;
        changeCardSettings(s, _store.clock(), cardName, () {
          s.cardClosingDays[cardName] = closingDay.clamp(1, 31);
          s.cardPaymentDays[cardName] = paymentDay.clamp(1, 31);
        });
        _putType(s, cardName, type);
        return true;
      });

  @override
  bool setCardType(String cardName, CardType type) => _store.transact('支払い方', (tx) {
        final ok = _canSetType(tx.data, cardName, type);
        if (!ok || !_putType(tx.data, cardName, type)) tx.unchanged();
        return ok;
      });

  static bool _canSetType(HouseholdState s, String card, CardType type) {
    final rules = BillingRules(s.view());
    return type.hasBill || rules.typeOf(card) == type || !rules.isUsedForCredit(card);
  }

  bool _putType(HouseholdState s, String card, CardType type) {
    if (BillingRules(s.view()).typeOf(card) == type) return false;
    changeCardType(s, _store.clock(), card, type);
    return true;
  }

  // 💡 カードを設定から外す。明細は消さない（過去の記録は残す）。
  //   カードの選択肢は明細に出てくるカード名も拾うので、過去データの表示は壊れない。
  @override
  void removeCard(String cardName) => _changeCard('カードを外す', cardName, (s) {
        s.cardPaymentDays.remove(cardName);
        s.cardClosingDays.remove(cardName);
      });

  // もう処理した請求は動かさない（bill_links.dart）
  void _changeCard(String label, String card, void Function(HouseholdState s) change) => _store.transact(
      label, (tx) => changeCardSettings(tx.data, _store.clock(), card, () => change(tx.data)));

  // ⚠️ 保存に失敗したら（容量不足など）、メモリを前のアイコンに戻して false を返す。
  //   保存は「全部そろったときだけ有効」なので、端末の家計データ・元のアイコンは壊れない。
  @override
  Future<bool> setCardIcon(String cardName, String? pngBase64) async {
    String? before;
    final saved = _store.transactAndSave('カードの画像', (tx) {
      before = tx.data.cardIcons[cardName];
      _putIcon(tx.data, cardName, pngBase64);
    });
    try {
      await saved;
      return true;
    } catch (_) {
      // 💡 戻した状態で保存し直す（これも失敗したら保存の状態に出たまま。前の整った保存は残っている）。
      //   取り込みが始まっていたら戻さない（取り込みが中身を置き換える）
      try {
        await _store.transactAndSave('カードの画像を戻す', (tx) => _putIcon(tx.data, cardName, before));
      } catch (_) {}
      return false;
    }
  }

  static void _putIcon(HouseholdState s, String cardName, String? pngBase64) {
    if (pngBase64 == null || pngBase64.isEmpty) {
      s.cardIcons.remove(cardName);
    } else {
      s.cardIcons[cardName] = pngBase64;
    }
  }

  @override
  void setInterestRate(String card, double rate) =>
      _store.transact('分割の金利', (tx) => tx.data.cardInterestRates[card] = rate);

  // 💡 照合の本体は lib/domain/gmail/reconcile.dart。1 回の取引（保存 1 回）で作り直す。
  //   ⚠️ 何も変わらなくても保存する（以前と同じ。明細の ID は作り直すたびに新しくなる）。
  //     自動同期（Phase 6）で「変わらないのに保存・ドライブへ上げる」のを止めるときは、ここで判定を足す
  @override
  ({int added, int removed}) reconcilePayments(Iterable<MailPayment> items,
          {DateTime? since, Map<String, DateTime>? mailReceivedAt}) =>
      _store.transact('Gmail の明細を作り直す', skipIfSame: true,
          (tx) => changeRows(tx.data, _store.clock(),
              () => reconcileMailPayments(tx.data, items, newId: _newId, since: since, mailReceivedAt: mailReceivedAt)));

  @override
  void markGmailSynced() => _store.transact('Gmail の初回取得済み', (tx) {
        if (tx.data.gmailFirstSyncDone) return tx.unchanged();
        tx.data.gmailFirstSyncDone = true;
      });
}
