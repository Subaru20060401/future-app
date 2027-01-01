// 💡 以前の版のアプリが保存し直しても、あとの版の記録を失わないための控え（lib/domain/household/kept_records.dart。GPT 第 4 回レビュー D・E）。
//   控えからどう戻すかは test/older_records_test.dart と test/gpt4。ここは、控えの中身・読める条件・どの版が書いたかの判定
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/household/backup_format.dart';
import 'package:my_counter_app/domain/household/household_codec.dart';
import 'package:my_counter_app/domain/household/household_state.dart';
import 'package:my_counter_app/domain/household/kept_records.dart';
import 'package:my_counter_app/domain/models/models.dart';

import '../support/old_app.dart';
import '../support/random_household.dart';
import 'household_codec_test.dart' show MapValues, fullState;

Map<String, dynamic> _exported(HouseholdState s) => jsonDecode(jsonEncode(HouseholdCodec.toExport(s.view()))) as Map<String, dynamic>;
KeptRecords _keptOf(HouseholdState s) => KeptRecords.of(s.view(), HouseholdCodec.toExport(s.view()));

/// 読めない値（あとの版で足した、文字で持つ記録ごと）
const _broken = {
  'cardTypes': ['', 'cash', 'CREDIT'],
  'chargeLinks': ['', 'x', 'card:A', 'card:A:2026-13', 'card:A:2026-12@きのう'],
  'settledAt': ['x', 'A|x|2026-12-10', 'A|100|2026-02-30'],
  'rowPayments': ['', '{', '[]', '3', '{"bank:a":"3"}', '{"bank:a":1.5}', '{}', '{"bank:a":100,"card:A:2026-12":-1}'],
  'rowTraces': ['', '{', '[]', '{"beside":3}', '{"row":{"amount":"3"}}'],
  'unsureDraws': [''],
  'billDifferences': ['', 'known', '{', '[]', '{"kept":-1}', '{"drawnAt":"きのう"}', '{"returned":{"b1":{}}}', '{"returned":{"b1":{"card:A:2026-12":0}}}'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('あとの版で足した項目は、全部 kItemsAddedIn にある（足し忘れると、以前の版が保存し直したときに失う）', () {
    // 公開中の版が実際に書いたファイルに無い項目
    final published = jsonDecode(File('test/fixtures/backups/2026-12-18_58d564a.json').readAsStringSync()) as Map;
    expect(kItemsAddedIn.keys.toSet(), backupKeys.toSet().difference(published.keys.toSet()));
    expect(kItemsAddedIn.keys.toSet(), keysAddedAfterVersion1.toSet());
    expect(kItemsAddedIn.values.toSet(), {for (var v = 2; v <= kBackupVersion; v++) v}, reason: 'どの形式も、項目を足した');
  });

  test('控えは、書いた中身の全部を往復する（全項目に値を入れたデータ）', () {
    final s = fullState(), kept = KeptRecords.parse(_keptOf(s).toText())!, export = _exported(s);
    expect(kept.items, {for (final key in kItemsAddedIn.keys) key: export[key]});
    expect(kept.rows.map((p) => p.toJson()), s.payments.map((p) => p.toJson()));
    expect([kept.ledger, kept.aliases], [s.foldedDebitKeys, s.cardAliases]);
    expect(kept.fields, {
      'balanceHistory': {
        'b1': {'salaryPayMonth': '2026-10', 'salaryBefore': 50000},
      },
      'subscriptions': {
        'sb1': {'endMonth': '2027-03'},
      },
    });
  });

  test('明細の写しは、残高・見込みに影響する期間だけ（残高を入力した日の 4 か月前の 1 日から。長くて 13 か月）', () {
    Payment on(DateTime d) => Payment(id: '$d', cardName: 'A', amount: 1, paymentDate: d);
    final s = HouseholdState()
      ..payments = [for (var m = 0; m < 36; m++) on(DateTime(2024, 1 + m, 15))]
      ..balanceEnteredAt = DateTime(2026, 11, 3);
    expect(_keptOf(s).rowsFrom, DateTime(2026, 7));
    expect(_keptOf(s).rows, hasLength(6)); // 7〜12 月
    s.balanceEnteredAt = DateTime(2024, 3, 3);
    expect(_keptOf(s).rowsFrom, DateTime(2025, 11)); // いちばん新しい 2026-12-15 の 13 か月前の月
    s.balanceEnteredAt = null;
    expect(_keptOf(s).rowsFrom, DateTime(2026, 8), reason: '残高を入力していないなら、いちばん新しい明細から数える');
    s.payments = [];
    expect([_keptOf(s).rowsFrom, _keptOf(s).rows], [null, isEmpty]);
  });

  group('端末の保存', () {
    HouseholdLoadReport read(HouseholdState into, Map<String, Object> values) =>
        HouseholdCodec.readStorage(into, MapValues(values), newId: () => fail('ID は重なっていない'));
    // あとの版で足した項目の、端末の保存のキー
    final keys = {
      for (final key in HouseholdCodec.toStorage(fullState().view()).keys)
        if (keysAddedAfterVersion1.any((k) => key == 'saved_${k.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}')}')) key,
    };

    test('以前の版が、ファイルを取り込んで保存した: メモの中の控えから、全項目を戻して読む（端末に残っていたキーは使わない）', () {
      expect(keys, hasLength(keysAddedAfterVersion1.length));
      final other = HouseholdCodec.toStorage((HouseholdState()..currentBalance = 1).view()); // 前にこの端末で使っていた中身
      final values = {
        ...HouseholdCodec.toStorage(fullState().view()),
        for (final key in {...keys, HouseholdCodec.kKeptRecordsKey, HouseholdCodec.kWrittenByKey}) key: ?other[key],
      };
      for (final key in keys) {
        if (!other.containsKey(key)) values.remove(key);
      }
      final back = HouseholdState(), report = read(back, values);
      expect(report.older!.kept, isNotNull);
      expect(_exported(back), _exported(fullState()));
    });

    test('更新の前から開いていたタブが保存した（メモの中の控えが消えた）: 別のキーの控えを使う', () {
      final values = {...HouseholdCodec.toStorage(fullState().view()), 'saved_payment_notes': jsonEncode({'gmail#1': 'メモ'})};
      final back = HouseholdState(), report = read(back, values);
      expect(report.older!.kept!.rows, hasLength(1));
      expect(_exported(back), _exported(fullState()));
    });

    test('どの値が 1 つ書き換わっても、以前の版が書いたと分かる。いまの版・もっと新しい版が書いたままなら、そろえ直さない', () {
      final values = HouseholdCodec.toStorage(fullState().view());
      expect(read(HouseholdState(), values).older, isNull);
      for (final MapEntry(:key, :value) in values.entries) {
        if (key == HouseholdCodec.kWrittenByKey || key == 'saved_data_updated_at') continue; // 変更時刻は中身ではない
        final other = switch (value) {
          final int v => v + 1,
          final bool v => !v,
          final List<String> v => [...v, 'x'],
          _ => '$value ', // JSON の後ろの空白（同じ中身でも、書いた文字が違えば別の版）
        };
        final mark = values[HouseholdCodec.kWrittenByKey]! as String, body = {...values}..remove(HouseholdCodec.kWrittenByKey)..remove('saved_data_updated_at');
        expect(isWrittenByThis(mark, body), isTrue);
        expect(isWrittenByThis(mark, {...body, key: other}), isFalse, reason: key);
        expect(isWrittenByThis(mark, {...body}..remove(key)), isFalse, reason: key);
        expect(isWrittenByThis('${kBackupVersion + 1}:0', body), isTrue, reason: '新しい版の印は計算し直せない');
        for (final old in [null, '', 'x', '${kBackupVersion - 1}:${mark.split(':').last}']) {
          expect(isWrittenByThis(old, body), isFalse);
        }
      }
    });

    test('読めない記録: いまの版が書いた印があれば断る。以前の版が書いたのなら、読める控えで戻す。控えも無ければ断る', () {
      final good = HouseholdCodec.toStorage(fullState().view());
      final names = {for (final key in keys) key.substring(6).replaceAllMapped(RegExp('_([a-z])'), (m) => m[1]!.toUpperCase()): key};
      for (final MapEntry(key: item, value: texts) in _broken.entries) {
        for (final text in texts) {
          final values = {...good, names[item]!: jsonEncode({'x': text})}..remove(HouseholdCodec.kWrittenByKey);
          final back = HouseholdState();
          read(back, values);
          expect(_exported(back), _exported(fullState()), reason: '$item $text: 控えから');
          values['saved_payment_notes'] = '{}';
          expect(() => read(HouseholdState(), values), throwsFormatException, reason: '$item $text');
          values[HouseholdCodec.kWrittenByKey] = writerMarkOf(values);
          expect(() => read(HouseholdState(), values), throwsFormatException, reason: '$item $text');
        }
      }
    });
  });

  group('中の形の確かめ', () {
    test('取り込み: 読めない記録が 1 つでもあれば断る（無いものとして読むと、一部だけ引いた確定が全額済んだことになる）', () {
      Map<String, dynamic> file(String item, String text) =>
          {'version': kBackupVersion, 'exportedAt': '2026-12-26T10:00:00.000', ..._exported(fullState()), item: {'x': text}};
      expect(_broken.keys.toSet(), kRecordFormats.keys.toSet());
      for (final MapEntry(key: item, value: texts) in _broken.entries) {
        for (final text in texts) {
          expect(() => parseHouseholdBackup(jsonEncode(file(item, text))),
              throwsA(isA<BackupFormatException>().having((e) => e.problem, 'problem', BackupProblem.broken).having((e) => '$e', '理由', isNot(contains('100')))),
              reason: '$item $text');
        }
      }
    });

    test('控えの方が読めなければ、控えは無いものとして扱う（例外にしない。家計データは読む）', () {
      final good = jsonDecode(_keptOf(fullState()).toText()) as Map<String, dynamic>;
      Object? parse(Object? m) => KeptRecords.parse(jsonEncode(m));
      expect(parse(good), isNotNull);
      for (final text in ['', '{', '[]', 'null', '3', '{}', '{"items":3}']) {
        expect(KeptRecords.parse(text), isNull, reason: text);
      }
      for (final key in ['rows', 'ledger', 'aliases']) {
        expect(parse({...good}..remove(key)), isNull, reason: key);
        expect(parse({...good, key: 3}), isNull, reason: key);
      }
      for (final MapEntry(key: item, value: texts) in _broken.entries) {
        for (final text in texts) {
          expect(parse({...good, 'items': {...good['items'] as Map, item: {'x': text}}}), isNull, reason: '$item $text');
        }
      }
      for (final (item, value) in [('salaryReceipts', [{'workplaceId': 3}]), ('reserveAmount', -1), ('reserveAmount', '3'), ('balanceStartedAt', 'きのう'), ('keptRows', [3])]) {
        expect(parse({...good, 'items': {...good['items'] as Map, item: value}}), isNull, reason: '$item $value');
      }
      // もっと新しい版の控えの、知らない項目は読み飛ばす
      expect(parse({...good, 'items': {...good['items'] as Map, 'somethingNew': 3}}), isNotNull);
    });

    test('この版が書く記録は、全部読める形（乱数の家計 20 件）', () async {
      for (var seed = 0; seed < 20; seed++) {
        final text = (await randomHousehold(seed)).exportJson(), m = jsonDecode(text) as Map<String, dynamic>;
        expect(parseHouseholdBackup(text), isNotNull, reason: '$seed');
        expect(KeptRecords.parse((m['paymentNotes'] as Map)[kKeptRecordsNote] as String), isNotNull, reason: '$seed');
        expect((withoutKeptRecords(m)['paymentNotes'] as Map).keys, isNot(contains(kKeptRecordsNote)));
        expect((m['paymentNotes'] as Map).keys, contains(kKeptRecordsNote), reason: '元の表は書き換えない');
      }
    });
  });
}
