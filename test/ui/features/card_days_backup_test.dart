// カードの締め日・引き落とし日のシートと、データのバックアップのシートのテスト（Phase 5-6b。以前は設定の画面の中で、画面のテストが無かった）。
// 💡 今日は 2026-11-10（火）10:00 に固定する。データは架空。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/domain/rules/card_type.dart';
import 'package:my_counter_app/app/data_transfer.dart';
import 'package:my_counter_app/domain/household/backup_format.dart' show kBackupVersion;
import '../../support/household_harness.dart';
import 'package:my_counter_app/ui/features/backup/view_models/backup_view_model.dart';
import 'package:my_counter_app/ui/features/backup/widgets/backup_sheets.dart';
import 'package:my_counter_app/ui/features/cards/view_models/card_days_view_model.dart';
import 'package:my_counter_app/ui/features/cards/widgets/card_days_sheet.dart';

import '../../support/test_app.dart';

/// 自動バックアップの偽物（一覧と、復元したファイルを覚える）
class _FakeTransfer implements DataTransfer {
  _FakeTransfer(this.files);

  final List<BackupFile> files;
  final restored = <BackupFile>[];

  @override
  Future<List<BackupFile>> listBackups() async => files;

  @override
  Future<void> restoreBackup(BackupFile file) async => restored.add(file);

  @override
  String exportJson() => throw UnimplementedError();

  @override
  String exportShiftsCsv() => throw UnimplementedError();

  @override
  Future<void> importJson(String text) => throw UnimplementedError();

  @override
  CsvImportResult importShiftsCsv(String text, {required bool replace}) => throw UnimplementedError();
}

void main() {
  final today = DateTime(2026, 11, 10, 10);

  // カード: Aカード（月末締め・27 日引落）、Bカード（15 日締め・10 日引落）。
  // 登録していない請求名「ギンコウヒョウキ」の明細が 2 件
  void seed(HouseholdHarness a) {
    a.cardPaymentDays['Aカード'] = 27;
    a.cardPaymentDays['Bカード'] = 10;
    a.cardClosingDays['Bカード'] = 15;
    a.currentBalance = 200000;
    a.payments.addAll([
      usage('Aカード', 3000, DateTime(2026, 11, 2)),
      bank('ギンコウヒョウキ', 5000, DateTime(2026, 10, 27)),
      bank('ギンコウヒョウキ', 6000, DateTime(2026, 11, 27)),
    ]);
  }

  Future<(HouseholdHarness, ProviderContainer)> setup() async {
    final app = await fixedApp(today);
    seed(app);
    final c = containerFor(app);
    addTearDown(c.dispose);
    return (app, c);
  }

  group('カードの締め日・引落日（ViewModel）', () {
    test('一覧は登録した順。締め日 31 は月末締め。未確認の請求名と明細の件数', () async {
      final (_, c) = await setup();
      c.listen(cardDaysProvider, (_, _) {});
      final s = c.read(cardDaysProvider);
      expect(s.cards, const [
        CardDaysRow(name: 'Aカード', type: CardType.credit, closingDay: 31, paymentDay: 27, icon: null),
        CardDaysRow(name: 'Bカード', type: CardType.credit, closingDay: 15, paymentDay: 10, icon: null),
      ]);
      expect(s.cards.map((r) => r.monthEnd), [true, false]);
      expect(s.unregistered, [(name: 'ギンコウヒョウキ', count: 2)]);
    });

    test('追加: 名前の前後の空白を除き、締め日・引落日を保存', () async {
      final (a, c) = await setup();
      expect(c.read(cardDaysActionsProvider).addCard(' Cカード ', '20', '5'), isNull);
      expect(a.cardPaymentDays['Cカード'], 5);
      expect(a.cardClosingDays['Cカード'], 20);
    });

    test('追加: 空の名前・登録済みの名前・読めない日・範囲外の日は何も変えない（以前は既定の日や丸めた日で保存していた）', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      final rev = a.store.revision;
      expect(actions.addCard('  ', '31', '27'), 'カード名を入力してください');
      // 登録済みの名前で追加すると、以前は Bカード の締め日・引落日を黙って上書きした
      expect(actions.addCard('Bカード', '31', '27'), 'このカードはもう登録されています（締め日・引落日はカードのメニューから変えられます）');
      for (final closing in ['', 'abc', '0', '32']) {
        expect(actions.addCard('Cカード', closing, '27'), '締め日は 1〜31 の数字で入力してください（31＝月末締め）', reason: closing);
      }
      for (final day in ['', '1.5', '0', '45']) {
        expect(actions.addCard('Cカード', '31', day), '引き落とし日は 1〜31 の数字で入力してください', reason: day);
      }
      expect(a.store.revision, rev);
      expect(a.cardPaymentDays, {'Aカード': 27, 'Bカード': 10});
      expect(a.cardClosingDays, {'Bカード': 15});
    });

    test('締め日・引落日の変更。読めない入力は何も変えない', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      expect(actions.saveDays('Bカード', ' 20 ', '1'), isNull);
      expect((a.cardClosingDays['Bカード'], a.cardPaymentDays['Bカード']), (20, 1));
      expect(actions.saveDays('Bカード', 'x', '1'), '締め日は 1〜31 の数字で入力してください（31＝月末締め）');
      expect(actions.saveDays('Bカード', '20', '32'), '引き落とし日は 1〜31 の数字で入力してください');
      expect((a.cardClosingDays['Bカード'], a.cardPaymentDays['Bカード']), (20, 1));
    });

    test('開いている間に一覧から外したカードは、保存しても戻ってこない', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      actions.remove('Bカード');
      expect(a.cardPaymentDays.containsKey('Bカード'), isFalse);
      expect(actions.saveDays('Bカード', '15', '10'), 'このカードは一覧から外されています');
      expect(a.cardPaymentDays.containsKey('Bカード'), isFalse);
      expect(a.cardClosingDays.containsKey('Bカード'), isFalse);
    });

    test('名前を変える: 空・同じ名前は何もしない、新しい名前は変更、登録済みの名前はまとめる', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      expect(actions.renameKindOf('Aカード', '  '), CardRenameKind.nothing);
      expect(actions.renameKindOf('Aカード', ' Aカード '), CardRenameKind.nothing);
      expect(actions.renameKindOf('Aカード', 'Zカード'), CardRenameKind.rename);
      expect(actions.renameKindOf('Aカード', ' Bカード'), CardRenameKind.merge);
      actions.rename('Aカード', ' Zカード ');
      expect(a.cardPaymentDays, {'Bカード': 10, 'Zカード': 27});
      expect(a.payments.where((p) => p.source == PaymentSource.usage).single.cardName, 'Zカード');
    });
  });

  group('支払い方（ViewModel）', () {
    test('追加・変更で選べる。選ばなければ名前から決まり、締め日・引落日と 1 回で保存する', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      expect(actions.typeOf('ポケットデビット'), CardType.debit);
      expect(actions.addCard('ポケットデビット', '31', '27'), isNull);
      expect(a.cardRepository.setCardType('ポケットデビット', CardType.debit), isTrue, reason: 'もうデビット');
      final rev = a.store.revision;
      expect(actions.addCard('生活用', '31', '27', type: CardType.debit), isNull);
      expect(a.store.revision, rev + 1);
      expect(actions.saveDays('Aカード', '20', '5', type: CardType.smbc), isNull);
      expect(a.store.revision, rev + 2);
      expect(a.store.state.cardTypes, {'生活用': CardType.debit, 'Aカード': CardType.smbc}, reason: '名前から決まるものは書かない');
      expect((a.cardClosingDays['Aカード'], a.cardPaymentDays['Aカード']), (20, 5));
    });

    test('分割払い・ローンに使っているカードは、デビットにできない理由を返す（日も変えない）。もうデビットなら、日は変えられる', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      a.addInstallment(name: '椅子', totalAmount: 30000, count: 3, cardName: 'Aカード', startDate: DateTime(2026, 11, 2));
      expect(actions.saveDays('Aカード', '20', '5', type: CardType.debit), '分割払い・ローンに使っているカードは、デビットにできません');
      expect((a.cardClosingDays['Aカード'], a.cardPaymentDays['Aカード']), (null, 27));
      expect(actions.addCard('ポケットデビット', '31', '27'), isNull);
      a.addLoan(name: '車', principal: 60000, totalCount: 12, startMonth: DateTime(2026, 11), method: 'ポケットデビット');
      expect(actions.saveDays('ポケットデビット', '31', '10', type: CardType.debit), isNull);
    });

    test('引かれ方の違うカードにはまとめない。理由を返し、何も変えない', () async {
      final (a, c) = await setup();
      final actions = c.read(cardDaysActionsProvider);
      actions.addCard('生活用', '31', '27', type: CardType.debit);
      final rev = a.store.revision;
      expect(actions.rename('Aカード', '生活用'),
          '「Aカード」はクレジット、「生活用」はデビットです。引かれ方が違うので、まとめていません');
      expect(actions.rename('生活用', 'Aカード'), startsWith('「生活用」はデビット'));
      expect(a.store.revision, rev);
      expect(actions.rename('生活用', 'メイン'), isNull);
      expect(a.store.state.cardTypes, {'メイン': CardType.debit});
    });
  });

  group('バックアップ（ViewModel）', () {
    test('自動バックアップの一覧の表示名', () {
      expect(backupLabelOf('pocket_maid_20261220_093015.json'), '2026/12/20 09:30');
      expect(backupLabelOf('other.json'), 'other.json');
    });

    test('シフトの CSV の取り込み結果の言葉', () {
      expect(csvImportMessageOf(const CsvImportResult(imported: 3)), '3件を取り込みました');
      expect(csvImportMessageOf(const CsvImportResult(imported: 1, skipped: 2, failed: 3, mismatched: 4)),
          '1件を取り込みました / 重複2件をスキップ / 3行は読めませんでした / 4件は給与を再現できず再計算');
    });

    test('書き出すファイル名の時刻はアプリの時計', () async {
      final (_, c) = await setup();
      expect(c.read(backupActionsProvider).fileNameOf('pocket_maid_backup', 'json'),
          'pocket_maid_backup_20261110_100000.json');
    });

    test('JSON の書き出し → 別の端末で取り込むと全部置き換わる。読めない JSON は何も変えない', () async {
      final (_, c) = await setup();
      final json = c.read(backupActionsProvider).exportJson();
      final other = await fixedApp(today);
      other.currentBalance = 1;
      final oc = containerFor(other);
      addTearDown(oc.dispose);
      await expectLater(oc.read(backupActionsProvider).importJson('{壊れた'), throwsA(anything));
      expect(other.currentBalance, 1);
      await oc.read(backupActionsProvider).importJson(json);
      expect(other.currentBalance, 200000);
      expect(other.cardPaymentDays, {'Aカード': 27, 'Bカード': 10});
    });

    test('シフトの CSV: 足すときは同じシフトをスキップ', () async {
      final (a, c) = await setup();
      final w = Workplace(id: 'cafe', name: 'カフェ');
      a.workplaces.add(w);
      addShift(a, shiftAt(w, DateTime(2026, 11, 2, 10), DateTime(2026, 11, 2, 15)));
      final csv = c.read(backupActionsProvider).exportShiftsCsv();
      expect(c.read(backupActionsProvider).importShiftsCsv(csv, replace: false), '0件を取り込みました / 重複1件をスキップ');
      final other = await fixedApp(today);
      final oc = containerFor(other);
      addTearDown(oc.dispose);
      expect(oc.read(backupActionsProvider).importShiftsCsv(csv, replace: false), '1件を取り込みました');
      expect(other.shifts.values.expand((l) => l), hasLength(1));
    });
  });

  group('画面', () {
    Future<HouseholdHarness> pumpButton(WidgetTester tester, void Function(BuildContext context) onTap,
        {List<Override> overrides = const []}) async {
      late HouseholdHarness app;
      await tester.runAsync(() async => app = await fixedApp(today));
      seed(app);
      await tester.pumpWidget(hostApp(
        app,
        MaterialApp(
          home: Scaffold(
            body: Builder(builder: (context) => FilledButton(onPressed: () => onTap(context), child: const Text('開く'))),
          ),
        ),
        overrides: overrides,
      ));
      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      return app;
    }

    Future<void> openMenu(WidgetTester tester, String card, String item) async {
      await tester.tap(find.descendant(
          of: find.widgetWithText(ListTile, card), matching: find.byIcon(Icons.more_vert)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('カード: 一覧・条件・未確認の請求名', (tester) async {
      await pumpButton(tester, showCardDaysSheet);
      expect(find.text('締め日 月末 ・ 引き落とし日 27日'), findsOneWidget);
      expect(find.text('締め日 15日 ・ 引き落とし日 10日'), findsOneWidget);
      expect(find.text('ギンコウヒョウキ'), findsOneWidget);
      expect(find.text('明細 2件'), findsOneWidget);
    });

    testWidgets('カードの追加: 理由を出して閉じない → 直すと閉じて一覧に出る', (tester) async {
      final app = await pumpButton(tester, showCardDaysSheet);
      await tester.tap(find.text('カードを追加'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('追加'));
      await tester.pump();
      expect(find.text('カード名を入力してください'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'カード名'), 'Cカード');
      await tester.enterText(find.widgetWithText(TextField, '引き落とし日'), '45');
      await tester.tap(find.text('追加'));
      await tester.pump();
      expect(find.text('引き落とし日は 1〜31 の数字で入力してください'), findsOneWidget);
      expect(app.cardPaymentDays.containsKey('Cカード'), isFalse);
      await tester.enterText(find.widgetWithText(TextField, '引き落とし日'), '4');
      await tester.tap(find.text('追加'));
      await tester.pumpAndSettle();
      expect(find.text('カードを追加'), findsOneWidget); // シートの行だけ（ダイアログは閉じた）
      expect(find.text('締め日 月末 ・ 引き落とし日 4日'), findsOneWidget);
      expect(app.cardPaymentDays['Cカード'], 4);
    });

    testWidgets('締め日・引落日の変更: 読めない締め日は理由を出し、直すと保存して一覧も変わる', (tester) async {
      final app = await pumpButton(tester, showCardDaysSheet);
      await openMenu(tester, 'Bカード', '支払い方・締め日・引落日・アイコンを変更');
      expect(find.byKey(const Key('card-icon-preview')), findsOneWidget);
      final closing = find.widgetWithText(TextField, '締め日（1〜31、31＝月末締め）');
      await tester.enterText(closing, '');
      await tester.tap(find.text('保存'));
      await tester.pump();
      expect(find.text('締め日は 1〜31 の数字で入力してください（31＝月末締め）'), findsOneWidget);
      expect(app.cardClosingDays['Bカード'], 15);
      await tester.enterText(closing, '20');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('締め日 20日 ・ 引き落とし日 10日'), findsOneWidget);
      expect(app.cardClosingDays['Bカード'], 20);
    });

    testWidgets('支払い方: 名前から決まる既定を見せ、変えられる。請求の無いカードは締め日・引落日を聞かない', (tester) async {
      final app = await pumpButton(tester, showCardDaysSheet);
      final paymentDay = find.widgetWithText(TextField, '引き落とし日（1〜31）');
      await openMenu(tester, 'Aカード', '支払い方・締め日・引落日・アイコンを変更');
      expect(find.text('クレジット'), findsOneWidget);
      expect(find.text('あとで請求・引き落とし'), findsOneWidget);
      expect(paymentDay, findsOneWidget);
      await tester.tap(find.text('クレジット'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('デビット').last);
      await tester.pumpAndSettle();
      expect(find.text('使った時点で口座から引かれる'), findsOneWidget);
      expect(paymentDay, findsNothing);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(app.store.state.cardTypes, {'Aカード': CardType.debit});
      expect(app.cardPaymentDays['Aカード'], 27);
      expect(find.text('締め日 月末 ・ 引き落とし日 27日'), findsNothing);
    });

    testWidgets('名前を登録済みのカードにすると、確認してからまとめる（キャンセルなら何もしない）', (tester) async {
      final app = await pumpButton(tester, showCardDaysSheet);
      await openMenu(tester, 'Aカード', '名前を変える・まとめる');
      await tester.enterText(find.byType(TextField), 'Bカード');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('Aカード を Bカード にまとめる'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(app.cardPaymentDays.keys, ['Aカード', 'Bカード']);

      await openMenu(tester, 'Aカード', '名前を変える・まとめる');
      await tester.enterText(find.byType(TextField), 'Bカード');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('実行する'));
      await tester.pumpAndSettle();
      expect(app.cardPaymentDays.keys, ['Bカード']);
      expect(find.text('締め日 月末 ・ 引き落とし日 27日'), findsNothing);
    });

    testWidgets('一覧から外す: 確認してから外す（明細は残る）', (tester) async {
      final app = await pumpButton(tester, showCardDaysSheet);
      await openMenu(tester, 'Aカード', '一覧から外す');
      expect(find.text('Aカード を外す'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(app.cardPaymentDays.keys, ['Aカード', 'Bカード']);
      await openMenu(tester, 'Aカード', '一覧から外す');
      await tester.tap(find.text('実行する'));
      await tester.pumpAndSettle();
      expect(app.cardPaymentDays.keys, ['Bカード']);
      expect(app.payments.where((p) => p.cardName == 'Aカード'), hasLength(1));
    });

    testWidgets('バックアップ: コピー用の書き出しは全データの JSON', (tester) async {
      await pumpButton(tester, showBackupSheet);
      await tester.tap(find.text('コピー/貼り付けで入出力'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('エクスポート（JSON・コピー）'));
      await tester.pumpAndSettle();
      final text = tester.widget<SelectableText>(find.byType(SelectableText)).data!;
      expect(text, contains('"version": $kBackupVersion'));
      expect(text, contains('"exportedAt": "2026-11-10T10:00:00.000"'));
    });

    testWidgets('バックアップ: 貼り付けの取り込み。読めなければ今のデータのまま、読めれば全部置き換わる', (tester) async {
      final app = await pumpButton(tester, showBackupSheet);
      late String json;
      await tester.runAsync(() async {
        final other = await fixedApp(today);
        other.currentBalance = 123456;
        json = other.exportJson();
      });
      Future<void> paste(String text) async {
        await tester.tap(find.text('開く'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('コピー/貼り付けで入出力'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('インポート（JSON・貼り付け）'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), text);
        await tester.runAsync(() async {
          await tester.tap(find.text('取り込む（全置換）'));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      // 最初に開いたシートを閉じてから、貼り付けの手順を通す
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await paste('{壊れた');
      expect(find.textContaining('読み込み失敗（今のデータはそのままです）'), findsOneWidget);
      expect(app.currentBalance, 200000);
      await tester.tap(find.text('キャンセル'));
      // 💡 SnackBar は順番に出る。失敗の知らせが消えるのを待ってから次へ
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await paste(json);
      expect(app.currentBalance, 123456);
      expect(find.text('インポートしました'), findsOneWidget);
      expect(app.currentBalance, 123456);
    });

    testWidgets('自動バックアップの復元: 一覧 → 確認 → 復元。キャンセルなら何もしない', (tester) async {
      const f = BackupFile(path: '/b/pocket_maid_20261220_093015.json', name: 'pocket_maid_20261220_093015.json');
      final fake = _FakeTransfer([f]);
      await pumpButton(tester, showRestoreBackupSheet, overrides: [dataTransferProvider.overrideWithValue(fake)]);
      expect(find.text('2026/12/20 09:30'), findsOneWidget);
      await tester.tap(find.text('復元'));
      await tester.pumpAndSettle();
      expect(find.text('復元の確認'), findsOneWidget);
      expect(find.text(replaceImpactOf(driveSyncOn: false)), findsOneWidget, reason: '同期・ほかの端末への影響を書く');
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();
      expect(fake.restored, isEmpty);

      await tester.tap(find.text('開く'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('復元'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('復元する'));
      await tester.pumpAndSettle();
      expect(fake.restored, [f]);
      expect(find.text('復元しました'), findsOneWidget);
    });

    testWidgets('自動バックアップが無ければ知らせるだけ', (tester) async {
      await pumpButton(tester, showRestoreBackupSheet, overrides: [dataTransferProvider.overrideWithValue(_FakeTransfer([]))]);
      expect(find.text('バックアップファイルがありません'), findsOneWidget);
      expect(find.text('バックアップから復元'), findsNothing);
    });
  });
}
