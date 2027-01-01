# ポケットメイド

シフト管理と家計予測の Flutter アプリ。バイトのシフトから収入を見積もり、
カード明細を Gmail から取り込んで、今月末・来月末・翌々月末の口座残高を予測する。

- 主に **Web 版**（GitHub Pages）で使う: https://subaru20060401.github.io/future-app/
- iOS アプリ版もあるが、無料の Personal Team 署名なので 7 日で失効する
- やりとりは日本語

## コマンド

```bash
flutter pub get
flutter test               # 変更したら必ず。お金の計算は特に
flutter analyze lib/
flutter run -d chrome
flutter build web --release --base-href /future-app/
```

`main` に push すると GitHub Actions（`.github/workflows/deploy-web.yml`）が
ビルドして Pages へ自動デプロイする。手作業のデプロイは無い。

iOS のビルドは macOS + Xcode でしかできない。Windows では Web と Android のみ。
実機更新に `flutter install` は使わない（アプリを一度消す＝端末内のデータが消える）。

## アーキテクチャ

- **サーバーも DB も無い。** GitHub Pages は静的ファイルを配るだけ。
  URL が公開されていても、他人が開くのは空のアプリ
- データは `SharedPreferences`（Web では localStorage、キーは `flutter.saved_*`）。
  **端末×ブラウザごとに完全に独立**している
- 端末間は Google ドライブの `appDataFolder` で同期する（`lib/app/sync/drive_sync.dart`）
- 状態管理は **Riverpod 3（コード生成なし）**。結線は `lib/app/providers.dart`。画面は ViewModel の状態を出すだけで **計算しない**
  家計の部品（Store・Repository・カレンダーへの書き出し・端末の設定・ドライブ同期の記録・自動バックアップ）と読込・取り込み・
  取り込みの鍵・保存の手順は `lib/app/household_session.dart` の `HouseholdSession`。`main.dart` が **1 つだけ** 作り、
  根の `ProviderScope` で `householdSessionProvider` に渡す（2 つ作ると保存の列と鍵が分かれる）。
  以前の全部入りの `AppState` と provider パッケージは 2026-12 に外した（戻さない。`architecture_test`）
  計算は `householdCalcProvider`（リビジョンか今（分）が変わったときだけ作り直して共有。取引の外で持ち続けない）。
  ⚠️ 1 つの計算の中では月ごとの予想の行を覚えている（`ForecastEngine._linesMemo`）。データを変えたあと、前に作った計算に聞き直さない
  ⚠️ Riverpod の自動の再試行は使わない（`noAutomaticRetry`）。`lib/domain`・`lib/data` は Riverpod を import しない。
  テストの入口は `HouseholdHarness`（`test/support/household_harness.dart`。本番の部品への転送だけ。計算・判定を書かない）。
  画面のテストは `hostApp(app, 画面)`（`test/support/test_app.dart`）で包む。
  画面は `lib/ui/features/<機能>/view_models`（不変の状態・操作は Repository へ）と `widgets`（`ConsumerWidget`）。
  形は `docs/migration-progress.md` の「5-2 の記録」「5-3a の記録」（フォーム）「5-3b の記録」（通信の操作）。View は `lib/app` を、ViewModel は material を import しない（`architecture_test`）。
  通信の操作の状態（実行中・失敗・完了）は `CommandState`（`lib/ui/core/command.dart`）。Gmail 連携の画面の操作は `gmailLinkProvider`（`lib/app/gmail_link.dart`）
  カレンダーへの書き出しを伴う操作（勤務先・予定の保存など）は `calendarLinkedActionsProvider` を通す（Repository は外部への副作用をしない）。
  書き出しの段取り（取り込み中は待つ・世代を比べてやり直す・同時に 2 回走らせない）は `lib/app/calendar_export.dart` の `CalendarExport`
  （どちらの画面も、合計・規則の判定は domain の計算に置き、画面は受け取った値を出すだけ）
- 層と置き場所:
  - `lib/domain/models/`: データ型と JSON
  - `lib/domain/rules/`: 日付の規則（`billing_dates.dart`・`japanese_holidays.dart`・`date_keys.dart`）と請求の規則（`billing_rules.dart`）・分割の規則（`installment_rules.dart`）、
    `lib/domain/forecast/`: 予想の行と月（`forecast.dart`）と予想の計算（`forecast_engine.dart`）
  - 計算は `lib/domain` の計算のクラス（`HouseholdCalc` が組み立てる: `BillingRules`・`IncomeCalc`・`ExpenseCalc`・
    `ForecastEngine`・`PendingQueue`）。家計データは読み取り専用の見え方（`HouseholdData`）で渡す。
    **計算を変えるときは lib/domain の側を変える**（画面・ViewModel・`lib/app` に計算を書き足さない）
  - ⚠️ `lib/domain` は `dart:*` と `lib/domain` だけを import する（保存・画面・外部サービス・Flutter は不可）。
    `DateTime.now()` も読まない。ID は `lib/domain/ids.dart`（`test/architecture_test.dart` で固定）
  - 保存の仕組みは `lib/data/stores/`（`HouseholdStore` が窓口: 保存の列・一時保存・復旧点＝`persistence_engine.dart`、
    起動時の回復＝`startup_recovery.dart`、取り込みの鍵と世代＝`import_gate.dart`、変更時刻）。端末の保存は
    `lib/data/services/key_value_store.dart` だけを通る（false も失敗。失敗しても困らないキャッシュ・トークンの写しは `tryPut`。
    端末ごとの設定・ドライブ同期の記録・画面ロック・Gemini の設定も通る。SharedPreferences を直接 import しない＝`architecture_test`）。
    家計データの正本は Store の `HouseholdState`（`lib/domain/household/household_state.dart`）。
    保存キー・読込・書き出しの形は `HouseholdCodec`（`household_codec.dart`）。家計データを変える入口は Store の `transact`
    （取り込み中は断る・保存の列・`revision` を上げる）と `HouseholdSession.saveData`
  - 家計データを変える窓口は Repository（抽象＝`lib/domain/repositories`、実装＝`lib/data/repositories`。Phase 4-6 で移した）。
    Repository は Store の `transact` だけで変える（`commit`・`saveData` を直接呼ばない。`architecture_test` で検査）。
    `saveData` を直接呼ぶのは `HouseholdSession` の読込・取り込み・保存のやり直しだけ（これも `architecture_test` で検査）。
    カレンダーへの書き出しなど外部への副作用は Repository でしない（戻り値を見て `CalendarExport` が行う）。
    ⚠️ 書き出しの通信を待っている間に中身が変わったら、作った予定を消す（残すと、どこからも消せない。`google_calendar_sync_test`）
  - Gmail の作り直しの照合は `lib/domain/gmail/reconcile.dart`、シフトの CSV は `lib/domain/shifts/shift_csv.dart`（反映はそれぞれの Repository）
  - モデル（`Payment` など）は **不変**（`final` と `copyWith`。2026-12-23 に 4-7 の判断を変えた。setter を足すと `architecture_test` が落ちる）。
    変えるときは `updateLoan(id, (l) => l.copyWith(...))` のように Repository に渡し、取引の中で行を差し替える。
    計算・画面が受け取るのは全項目の読み取り専用の見え方（`HouseholdData`）。同じ行かは `identical` ではなく ID で比べる
  - 取引（`transact`）は **正本の写しに書き、終わってから差し替える**。途中で例外なら何も残らない。本文は同期だけ・入れ子は不可
  - 起動の段階は `StartupPhase`（読込中・正常・回復・失敗）。**失敗の間は編集・保存・ドライブ・Gmail の反映・カレンダー・自動バックアップを
    全部断る**（`isLoaded` を見る）。外へ書く入口を足したら同じ確認を足す（`test/startup_phase_test.dart`）
  - 端末の値は厳しく読む（`HouseholdCodec.readStorage`）: 読めない値を黙って捨てない（捨てると次の保存で消える）。例外にして失敗の段階にする
- バックアップの取り込み（手動・復元・ドライブ）は `parseHouseholdBackup`（`lib/domain/household/backup_format.dart`）で形式・項目・型を
  確かめ、新しい入れ物に読んでから差し替える。⚠️ **書き出しに項目を足す・意味を変えるときは `kBackupVersion` を上げ、`_laterKeys` の最後と
  `_schema` に足す**。以前の版が書いた `test/fixtures/backups/` が取り込めることを確かめる
  値の範囲（実在する日付・年月・1〜31 日・整数か）も `_schema` で見る。⚠️ 範囲を狭めるときは、以前の版が書けた値を断らないことを
  git の履歴で確かめてから。「計算が終わらない・無限大になる」を理由に断らない（端末にある値が戻せなくなる。計算の方を直す）
- **入力の範囲は `lib/domain/rules/value_limits.dart` の 1 か所**（金額・年利・倍率・回数・休憩・日）。取り込みの範囲（`_schema`）は必ずこれより広い。
  画面は `readYenInput` などで読み、読めない値は **黙って 0・既定値にせず理由を出す**。率を欄に出すときは `rateText`（丸めない）。
  確認が漏れても、バックアップから戻せない値は Store の取引が断る（`unrestorableAt`）。境目は `test/input_round_trip_test.dart` に足す
- **以前の版が書いたデータ**（公開中の版＝形式 1。更新の前・別の端末や古いタブが書き戻したもの）は、読込・取り込みで 1 回だけ
  `settleOlderRecords`（`lib/domain/household/older_records.dart`）でそろえる。設計は `docs/bill-and-debit-design.md` §10。
  どの版が書いたかは、形式の番号と、端末の保存の印（`saved_written_by`＝書いた値の全部から作る）で決める。⚠️ 新しいキーがあるかでは決めない（以前の版は
  知らないキーを消さずに残す）。以前の版が捨てる記録は、控え（`kept_records.dart`）を `paymentNotes` の 1 件と `saved_kept_records` に入れてある
  （中身の比較・画面には出さない）。残高・基準日・履歴の額は変えない・何度でも同じ・**決まらなければ済みにせず聞く**（`unsureDraws`）。
  **控えがあるとき、以前の版で変えた名前・締め日・引落日・支払い方・分割は、変える前に戻して、いまの版の手順で変え直す**（`older_card_replay.dart` の
  `RenamesSince.redo`）。⚠️ 食い違いを 1 つずつ継ぎ足して直さない（組み合わせで漏れる）。カードの設定・支払い方を変える操作を足したら、ここと
  `older_card_names_invariant_test` にも足す。以前の版が付けた処理済みの印は、ありえた中身を全部挙げて、引いた額と合うものを選ぶ
  （`older_card_marks.dart`。順番ごとの手計算は `older_card_sequence_test`）。
  ⚠️ **控えは、同じ家計の続きと確かめられるときだけ使う**（`record_lineage.dart`）。以前の版で別のバックアップに入れ替えても、端末の別のキーの控えは
  残っている（使うと、前の家計の記録がよみがえる）。確かめられなければ取っておき、ホームで本人が選ぶ（`set_aside_records.dart`・`lib/app/set_aside.dart`）。同じ家計でも、
  メールのある明細が跡も無くなくなっていたら、前のバックアップに戻したのかもしれないので聞く。選ぶ操作は、確認に出した控え・家計の版と同じときだけ行う
  ⚠️ **済みと言えるのは、引いた額・確定の額で説明できる中身だけ**。印があるだけでは、いま見えている中身が済んだとは言えない（消した中身を引いた印・
  額の無い「残高はそのまま」）。説明できない分は残して、知らせて聞く（2,016 件の総当たり＝`older_unproven_test`）。見込みで引いた額は
  1 円まで同じときだけ（近いだけなら聞く＝`older_unproven_amounts_test`）。控えが無いときは、引いた額と合う中身でつなぎ
  （`older_card_names.dart` の `joinOlderNames`）、決まらなければ聞く
  ⚠️ 以前の版は、カードの支払い方を **名前だけで** 決める（いまの版でデビットにしたカードを、請求として聞いて引く＝`_billedThere`）・デビットの台帳の行の
  名前を変えない（`settleOldLedger` で明細と 1 対 1 につないでそろえる）。ここを直したら、中身が定期・ローンだけのカードとデビットも入れて確かめる
  文字で持つ記録を足したら `kRecordFormats` に読めるかの確かめを、項目を足したら `kItemsAddedIn` を足す（読めない記録は「無い」とみなさずに断る）
- 取り込みの入口は 2 つ。`importJson`（本人の復元・ファイル）は **この端末の変更**（変更時刻を新しくする）、`importFromDrive` は
  **同期済み**（時刻を付けない）。取り違えると、復元した中身が別の端末の内容で静かに上書きされるか、同期が終わらなくなる
- 年月（`yyyy-MM`）の読み書きは `lib/domain/rules/date_keys.dart` の `monthKey`・`readMonthKey`（無い・null は null、不正は例外）だけ。
  不正な年月を黙って null にしない
- 「今日」は注入した時計（`HouseholdSession.clock`。画面は `todayProvider`・`nowProvider`）。計算・判定で `DateTime.now()` を直接読まない（テストで時刻を固定するため）
- カードのアイコンは `lib/ui/card_icon.dart` の `CardIcon` 1 つ（自分の画像 `cardIcons`＝`saved_card_icons`、無ければ既定のマーク）。
  画像は端末で 96×96 の PNG に縮小して保存（`card_icon_image.dart`）。⚠️ 公式ロゴは同梱しない（配布できる条件の素材が無い）
- 見た目の決まりと共通部品は `lib/ui/`（`tokens.dart`・`theme.dart`・`components.dart`・`form_parts.dart`・`chart_parts.dart`。一覧は
  `docs/design-system.md`）。画面に色・文字の大きさを直接書かない。コントラスト 4.5 以上（`test/ui/theme_test.dart`・全画面は `contrast_test.dart`）。
  背景に直接置く文字は `BackdropColors.of(context)`（背景がナイトのとき明るくなる）。短い知らせは `showNotice`（`SnackBar` を直接使わない）、
  戻せない操作の確認は `confirmAction`。色だけで区別しない
  （金額は +/− と言葉、状態は「確定」「見込み」「要確認」の文字、カレンダーの印は形も変える）。
  金額の表記は `money_format.dart` の `yen()` 1 か所（¥85,000 ／ −¥5,000 ／ +¥5,000）
- Google 連携（Gmail・Drive・Calendar）の窓口は `lib/gmail_service.dart` の `GmailService.instance`。同じトークンを使う。
  通信は全部 `TimeoutClient`（30 秒）を通る（返ってこない通信で同期が止まらないように）。
  中身は `lib/data/services/google/`（認証＝`google_auth_service.dart`、Gmail API の呼び出し＝`gmail_api.dart`、
  ドライブのファイル＝`drive_backup_file.dart`、カレンダー＝`calendar_api.dart`）
- カレンダーは Google カレンダーの専用カレンダー「ポケットメイド」へ一方向で書き出す
  （`lib/google_calendar_sync.dart`）。iOS/Mac の純正カレンダーには端末側で Google アカウントを
  追加すれば届く。Apple 側の連携は二重になるので外した

## お金の計算で壊してはいけないこと

どれも実際に踏んだもの。このアプリのバグは画面を壊さず **金額が静かに間違う** 形で出る。

- **二重計上ゲート**: **本人が残高を書いた日**（`balanceWrittenAt`）より後の支出・入金だけ予想に入れる。
  ゲートは「残高の予想」だけに使う。履歴・推移・年間支出（利用月の支出）には使わない
  ⚠️ 残高が動くたびに進む `balanceUpdatedAt` を使わない（2026-12-24 まで使っていて、ATM の引き出しや 1 件の処理だけで、同じ日までの
  まだ処理していない引き落としが予想から黙って消えた）。使うのは、着いたかを聞く画面が無い入金だけ
  （PayPay の出金・勤務先を登録していないときの給料。`_unaskedInclude`）。予想に行を足すときは、確認待ちで聞けるかを先に確かめる
- 金額は 3 つの意味を混ぜない（`docs/archive/2026-11-refactor/architecture-plan.md` §11）:
  ① 利用月の支出（`expenseBreakdownOf`）② 支払日の入出金 ③ 残高の予想（②のうちゲートより後）
- **予想の式は 1 か所**: 月末・内訳・日ごとの並び・最低残高・足りない日は、すべて `forecastMonths` の行から作る。
  足し引きを増やすときは `ForecastEngine._forecastLinesOf`（`lib/domain/forecast/forecast_engine.dart`）にだけ足す
  最低残高・足りない日・自由に使える金額は、**同じ日は出金が先、入金が後**（銀行の処理順は分からないので、慎重な側）
- 予想の行（`ForecastLine`）には「前回と同じ動きか」が分かる `key` を必ず付ける（`salary:勤務先:月` など。額・日付・表示名を入れない。
  変わると「なくなった」＋「増えた」に見える）。見込みが変わった理由（`forecast_change.dart`）の **合計は必ず月末の差と一致** させる
  （残りは「残高の修正など」にまとめ、説明を作らない）。比べる記録は端末ごと（`local_forecast_baseline`）で、取り直すのは「確認した」・初回・本人の復元だけ
- 予想の行は **実際の日付の月** に入れる（月末が休みで翌月にずれた引落は翌月の予想に入る）。残高を書いた日より後でまだ処理していない
  先月までの行は、今月に入れる。**データが同じなら、日付が進むだけでは月末の見込みは変わらない**（`test/forecast_month_turn_test.dart`）
- 銀行の休業日は土日祝＋年末年始（12/31〜1/3）。年末年始は `isBankHoliday` だけで、祝日（`isJapaneseHoliday`）には入れない
- 確認待ちの引き落とし（`pendingDraws`）は予想と同じ日付・金額の規則（`cardBillAmountOf`）。
  ただし予想のゲートでは消さない（処理したときだけ消える）
- **日付が過ぎた支払い・入金は確認待ちに出す**（`pendingDraws`・`dueSalaries`・`duePlannedIncomes`）。カードの引き落とし・
  口座振替/手動の定期・予定支出・口座払いのローン（月々・頭金）・給料・予定入金。⚠️ 出さないと、残高を書き直す
  （基準日が進む）だけで予想から黙って消える。処理済み（引いた／入っていると確かめた）は予想からも外す
  （`handledDrawIds`・`paidPlannedExpenseKeys`・`salaryReceipts`）。新しい支払いの種類を足すときは確認待ちにも足す
- **入金・反映の操作は「もう処理したか」を取引の中で見る**（`receivePlannedIncome`・`receiveSalary`・`applyDepositNotice` など）。
  処理しなければ false を返し、画面が理由を出す。印は予定・勤務先と月・通知の ID で見る（金額では見ない＝同じ額の別の入金は受け取れる）。
  入金の操作を足したら `test/double_receipt_test.dart` の表に足す
  あわせて **画面で見ていた内容（額・日付）のままか** も取引の中で見る（開いたままの画面の古い額で反映しない）。本人が打った実際の額は
  `actual` で別に渡す（引き落としは、打ったときも見せた額のままかを見る。打った額は、見せた額についての答え）。操作を足したら `test/stale_screen_test.dart` の表にも足す
- **給料の 3 つの日付を混ぜない**: 勤務月（実給料の保存先）・支払月（休みでずらす**前**の給料日の月。**受け取り済みの識別**）・
  入金日（ずらした後の実際の日。予想・確認待ち・カレンダー）。月末払い＋翌営業日などでは同じ月に 2 回入る。
  対応は `lib/domain/income/paydays.dart` の `Payday` だけで作る（「入金日の月 − ずれ」を書かない。`architecture_test`）
- 受け取りの記録の正本は `salaryReceipts`（勤務先 ID＋支払月）。変えるのは `lib/domain/income/salary_records.dart` だけ。
  `paidSalaryKeys` は、公開中の版で開いても未受け取りに戻らないための**写し**と、以前の記録の移行にだけ使う（消さない）
- どの給料の入金かは **本人が選んだ支払月を Repository に渡す**（入金した日から決めつけない）。候補が 1 つに決まらなければ選ぶまで反映しない
- 以前の記録で、どの給料か分からないもの（`UnresolvedReceipt`）は候補を**全部受け取り済みのまま**にして本人に聞く。未受け取りに戻さない・
  推測で決めない。移行と確認では残高・基準日・履歴を変えない。規則は `docs/salary-month-design.md` §4・§10
- 給料の取り消しは、その行の支払月だけ外し、実給料は受け取る前の値に戻す（そのあと本人が直していたら触らない）。
  以前の行で月が決まらなければ外さずに知らせる（推測しない）
- **辞めた勤務先は削除せず「退職済み」にする**（`Workplace.retiredOn`）。印は計算に使わない（予想・確認待ち・推移は 1 円も変わらない）。
  変わるのは選ぶ一覧だけ。完全に削除できるのは関係するデータ（`workplaceUsageOf`）が 1 つも無いときだけで、取引の中で断る。
  勤務先を選ぶ一覧を足したら退職済みを外す（編集中のシフトの勤務先だけは残す）
- 勤務先の ID を持つシフトから勤務先を作り直さない（`migrateWorkplaces`。既定の給料日の別の勤務先ができて金額がずれる）。
  見つからない ID のシフトは `unlinkedShifts` として知らせ、本人が選んだ勤務先につなぐ
- シフトは入れたときの時給・手当を持つ（勤務先の設定を変えても、入れてあるシフトの給料は変わらない）。編集で勤務先を選び直していなければ、
  元の勤務先の ID・手当を残す。まとめて足すときは **その日の** 時給の期間を使う（最初の日の時給で全部足さない）
- 入力で **受け取れない組み合わせは、黙って捨てずに理由を返す**（額だけの頭金・該当する日の無い繰り返しなど）
- 分割払いの金利は、変換・追加・編集とも `installment_rules.dart` のカードの規則。「手数料なし」を選んだときだけ 0%
- 入出金の履歴の「記録を追加」の行（`BalanceEntry.recordOnly`）は残高を動かしていない。取り消しても残高を動かさない
  （以前の版の行は印が無く、取り消すと残高が動く。推測で印を付けない）
- **確認待ちと予想は同じ判定を使う**。銀行の確定 1 通の「まだ処理していない額」は `ForecastEngine.unhandledBankAmountOf` 1 か所
  （見込み・ローンの方で処理したあとに確定が届いても、もう一度出さない）。予想で引くものは必ず確認待ちにも出す（引き落とし日を設定していない
  カード・カード未設定の分割払いも。残高を書いた日より後のものは 62 日より古くても）。`test/forecast_pending_gaps_test.dart`
- **確認待ちを予想どおりに処理しても、月末の見込みは 1 円も変わらない**（`forecast_handling_invariant_test`。乱数の家計で、1 件ごとに確かめる）。
  予想・確認待ち・残高のどれを変えたときも、これが落ちたら二重か数え忘れ。銀行の確定は 1 通ごとに残高を書いた日と比べ、落ちる日ごとの行にする
- 確認待ちをどこまでさかのぼるかも、予想と同じ起点（`balanceWrittenAt`）から数える。残高を動かす操作は `_balanceMoved` を通す
  （書いた時刻の記録が無い以前のデータでは、動かす前に起点を残す）
- カード名を変える・まとめるときは、処理済みの印（`handledDrawIds` の `card:名前:月`）と履歴の行も張り替える（抜けると二重に引く）。
  まとめる前と後で、見込みで引くか・確認待ちに出るかが 1 件でも変わるなら、何も変えずに先に処理してもらう（`UnsettledBill`）
- 日付の行に時刻を付けない（`PlannedExpense`・`PlannedIncome` の `dateIn` が落とす）。同じ日かの判定・ゲートは日付だけで比べる
- **確認待ちは二重に引かない**: `applyDraw`・`skipDraw` は処理済みなら何もしない（判定は `BalanceRepository` の取引の中。画面ではしない）。
  「入力した残高に含まれているか」は `drawReflectionOf` の推定で、断定しない（同じ日は判断できない）。
  判断には `balanceEnteredAt`（残高そのものを入力した時刻）を使い、入金・引落の反映で進む `balanceUpdatedAt` は使わない
- **請求の月と実際の引落日は別**: 銀行確定・請求予定が何月の請求かは `billMonthOf` 1 か所で決める（金額では決めない）。
  設定の引落日から一意に決まらなければ「判定できない」として確認待ちで選んでもらい、それまで予想に「要確認」を付ける。
  `PaymentSource.bank` を月で絞るときは、日付の月ではなく必ずこれを使う
- **カードの請求を組み立てるのは `lib/domain/expense/card_bills.dart`（`CardBills`）だけ**。予想の行・確認待ち・カレンダー・内訳・試算は、
  全部この一覧から出す（別々に集めると、額・日・出る／出ないが食い違う。2026-12-24）。銀行の確定は 1 通ごとに、その日付で出す
- **カードの設定・名前を変えても、処理した請求の中身・月・処理の状態は変えない**。締め日・引落日・支払い方・一覧から外す・改名・まとめる操作は、必ず
  `lib/domain/household/bill_links.dart` の `changeCardSettings`・`changeCardType`・`mergeCardBills` を通す（前と後の請求を比べて、動かしては
  いけないものだけ `chargeLinks`＝中身→請求の行き先に書く）。まだの請求は新しい設定で計算し直す。同じ月に処理の状態の違う請求が
  2 つあれば、2 件目の ID に `#2` を付ける。乱数の `card_settings_invariant_test`・2 枚の状態の総当たりの `card_merge_matrix_test` が落ちたら、
  二重か数え忘れ
- **定期・ローン・分割の支払い方・日付・カードを変える、消す操作は、必ず `changeCommitments`（`commitment_changes.dart`）を通す**
  （通さないと、口座振替で引いた回がカードの請求にもう一度入る）。済んだ回は、その 1 回に印（`handledDrawIds`）を付け、
  **どこで数えたかを `settledAt` に残す**（値の意味は `bill_link.dart`）。印のある回は、どのカードの請求にも入らない。
  ⚠️ 済んだ回を「処理済みの 2 件目の請求」として残さない（あとから届いた確定が、その 2 件目のものとみなされて消える）。
  まだの回が、変えたあとで処理済み・確定済みの請求に入るときは、別の 1 件（`#2`）にして聞く（混ぜると、引かれないまま見込みから消える）。
  明細を消す・作り直す・確定が何月の請求かを変える操作は `changeRows`（`row_changes.dart`。数えた確定がなくなったら、まだに戻す）を、
  処理の取り消しは `reopenDraw` を通す。済んだ印（`handledDrawIds`・`settledAt`・`rowPayments`）の付け外しは `settled_marks.dart` だけ。カードの設定・名前を変える・まとめる前には `pinConfirmedBills`（確定で数えた支払いを、額が変わる前に固定する）。
  `commitment_change_invariant_test`・`far_forecast_invariant_test`（1 年先の見込みが変わったら、二重か数え忘れ）
  デビットのカードも、クレジットの頃の請求の記録を持っている（設定・名前を変えるときは `_asBilled`）。請求の番号は、名前を変えても詰めない
- **メールがなくなっても、残高に反映した明細は残す**（`keepsWithoutMail`。デビットの利用・引いた確定・済んだ請求の利用）。まだの明細はメールに合わせて
  なくし、戻ったときに要ること（その確定・その利用で何を数えていたか・一緒にあった手入力）を `rowTraces` に覚える。
  ⚠️ メールがなくなった・戻っただけで金額が変わったら、書き留めずに推定している所がある（`mail_loss_invariant_test`。設計は
  `docs/bill-and-debit-design.md` §9。2026-12-26 の R1〜R8 は全部これ）
- **支払い方・カードの設定・名前・処理の状態・明細を変える操作は、`withLostRows`（`row_changes.dart`）で包む**（上の `change…` の関数は、もう
  包んである。操作を足したら同じように包む）。なくなった明細を戻してから変え、もう一度なくすので、「なくなっている間に変えた」が
  「なくさずに変えた」と同じになる。⚠️ 操作ごとに条件を足して直さない。
  ⚠️ 戻している途中の姿で決めたこと（確定の行き先・何円分が済んだか）を残さない（`holdPlacedRows`・`_keepPaidParts`）
- **請求の中身を増減する操作（明細・定期・ローン・分割を足す、戻す、分割にする）は `changeContents`（`row_changes.dart`）を通す**。確定の額と
  ぴったり合っていた請求は、中身が 1 件増えるだけで「残りも済んでいる」と分からなくなるので、その前に「この確定で数えた」と残す（`keepCounted`。
  `changeRows`・`changeCommitments` の中の 1 か所だけ。操作ごとに固定する処理を書かない）。素の `payments.add` などで足すと、あとで支払い方を
  直したときに、もう払った分をもう一度引く（メールがなくならなくても起きる。2026-12-26）
- **同じ月に請求が 2 件（`#2`）あるときは、済んだ確定がどちらのものかを書き留める**（`linkPlacedRows`。請求を分ける・確定がなくなる前は
  `linkMonthRows`）。書かないと、中身が変わったときに、額の近い方の確定とみなして、引いた分をもう一度聞く
- **確定 1 通を何回かに分けて済ませたら、どの処理が何円分かを `rowPayments` に残す**（中身・設定を変える前にも。`partly_paid_bills_test`）（読むのは `CardBills.paymentsOf`）。「確定の ID が処理済み＝全額済み」と
  読まない（先に引いた分を取り消しても、まだに戻らなくなる）
  ありえない記録（空・向きが逆・合計が確定の額を超える）は、取り込みの前に断る（`isPossiblePayments`。0 円は正しい）。済ませた額は、本人が引いた事実なので、
  確定の額が変わっても書き換えない（いまの確定に充てる分は `CardBills.paymentsOf` が読むときに決める。説明できない間だけ、済ませたときの確定の額を
  `was` に残す＝`keepPaidAmounts`。確定の額が変わる操作を足したら通す）
- **「実際に引いた額」と「済んだと確かめた範囲」を混ぜない**（`row_records.dart`。2027-01-01）。`rowPayments` の数は引いた額（事実）で、確定が変わっても書き換えない。
  違う額を打って引いたら、出ていた額を `settled` に、そのときの請求の様子（`CardBills.stateOf`）と一緒に書く。様子が変わったら、引いた額で数え直す。
  引いた額の正本は入出金の履歴の行。**300 件を超えても、済んだ支払いの引いた額・残高に戻した額の行は消さない**（`trimHistory`）。公開中の版が消した分は控えから戻す
  （`history_rows.dart`）。履歴・`rowPayments` を触ったら `paid_amount_test`・`bill_difference_invariant_test`
- **なくなっていた確定が戻ってきただけなら、充て先・中身を決め直さない**（`difference_notes.dart` の `_isBack`・`commitment_changes.dart` の `_restoredBills`）。何が入って
  いるかは、なくなる前に決まっている。そろっていない間の姿を書き留めると、引いた額を 2 通の両方に数える
- **確定に充てる額は、いつも「実際に引いた額 − 残高に戻した額 − ほかの確定に充てた額（なくなっている確定も）」まで**。見込みの額・確定の額で数えている所が残っていると、残りが
  黙って消える（2027-01-01 に 7 か所あった）。引いた履歴の行は、処理済みの印と一緒に消す（`reopenDraw` の `entry`。先に消すと「見込みの額を引いた」と書き留める）。
  請求・履歴・`rowPayments` を触ったら `conservation_invariant_test`（どの順番で操作しても、引いた合計 ＝ 確定の合計）を、種を変えても流す
- **見込みで引いたあとに届いた確定の差額**（`docs/bill-difference-proposal.md`）は、別の計算にしない。届いた確定に、引いた額を `rowPayments` で充て
  （`difference_notes.dart` の `matchEstimates`。`changeRows` の中の 1 か所）、足りない分は「確定の残り」として、いまある仕組みで聞く。`billDifferences` に
  額の写しを書かない（書くのは、引いた時刻・残高に入っていると確かめただけの処理・戻した行・「そのまま」の額）。守ること: 残高は本人が押すまで動かさない／
  残高に入っているか分からない差額（`isUnsure`）は、**見込みにも一括処理にも入れない**／引くものと戻すものを相殺しない／充てる額は、変わった分を
  継ぎ足さず、いつも「いまある確定・引いた履歴・残高に戻した額」から決め直す（継ぎ足すと、確定がなくなる・替わる・戻る間の処理で漏れる）。決め直すのは、確定が
  届いた・なくなった・額や月が変わった・戻したのを取り消したときだけ（明細が変わらないのに決め直すと、設定を直して戻す途中で、別の請求の分を取り込む）。聞くのは `differencesSince` 以後に
  受け取った確定だけで、以前の版で届いていたものは `known`。`bill_difference_test`・`bill_difference_invariant_test`
- **確定の額は、中身と数円〜数百円ずれるのがふつう**（割引・手数料・端数）。「この確定で数えたか」は `CardBills` の `countsAll`・`counts`・`excludes`・
  `mayInclude`・`isNearly` だけで決める（基準の表は設計 §4。「ぴったり合うときだけ」にも「少し近づくなら」にもしない。どちらも金額が黙って間違った）。
  もう引いた確定の中身は動かさず、まだの支払いも混ぜない。まとめる向き（A を B に・B を A に）で結果を変えない。
  **名前だけを変えるときは請求を計算し直さない**（`isNewName`。計算し直すと、分けておいたまだの支払いが確定に入って消える）
- **「確定に入っているかもしれないので、別には聞かない」と決めたら、どの請求に入れたかを書く**（`putEnteredPlace`＝`chargeLinks` の `e:年月:支払い`）。
  入っていると分かったのとは違うので、ほかの所へ直したら「まだ」に戻り、同じ所へ戻したら同じように入る。⚠️ 書かないと、間違えて直して、すぐ
  戻しただけで消える（2026-12-27）。確定の額に入りきらない支払いは入れない（`_isOver`）。2 通の余りは足さない。
  `chargeLinks` の値を並べて見るときは `placedLinks`。**直して戻したら元どおり**が落ちたら（`round_trip_invariant_test`・手計算は
  `put_back_test`・`put_back_combined_test`）、決めたことを書き留めずに推定している所がある
  ⚠️ 「この確定で数えた」という記録が 1 つあるだけで、確定の中身が全部分かったとみなさない（`CardBills._isRecorded`）
- **Amazonマスターの請求が三井住友のどの確定に入っているかは、`CardBills._amazonInSmbc` の 1 か所で決め、入っていないと決めたら書く**（`noteApart`＝`chargeLinks` の
  `n:確定`）。書いたものは見直さない。読むのは `CardBill.coveredBy`・`confirmationOf`（「三井住友の 1 通目」を自分で選ばない）。確定の余りを見るときは
  `wholeOf`（Amazonマスターの分も中身に入れる）。⚠️ 操作のたびに額で決め直すと、まだの支払いが確定に紛れて消える（2026-12-27。手計算は `amazon_in_smbc_test`）
  片方だけ引いてある確定に「この確定で数えた」と書くときは、見込みで引いた額も書く（`_pinCounted`）。⚠️ 書かないと、残りが引かれないまま消える。確定に充てた額の記録
  （`rowPayments`）は、支払い方を戻すたびに書き直さない（`amazon_drawn_test`）
- **請求の通知（`billing`・`bank`）は買い物ではない**。カード・日・額が同じなら同じ買い物、という照合は `PaymentSource.isPurchase` で絞る
  （絞らないと、引き落とし日にした同じ額の買い物・Amazon の注文・分割が黙って消える。`bill_is_not_purchase_test`）
- **同じ取引かは、まずメールの ID で見る**（`reconcile.dart` の `isOwn`）。カード・額・日時の一致で見るのは初めてのメールだけ（2 枚をまとめると、
  別の確定が同じ内容になる。額が直って、消した明細と同じ額になることもある）。どちらを残すかを、取得した順番で決めない
- 以前の版のデータで、引いた確定がもう無いときは、まだの候補がちょうど 1 つで、いちばん近い引き落とし日のもので、額も合うときだけつなぐ
  （`linkGoneDraws`・`GoneDraws.matchOf`。額が同じだけでは決めない）。決まらなければ済みにせず、
  確認待ちで知らせる（`DrawReflection.maybeDrawn`。「まとめて引く」に入れない）
- 「済んだか」を額から推定するときは、差が半分より小さくならなければ「まだ」に残す（黙って済みにすると気付けない）。
  確定が来ただけの請求の中身を固定するのは、額がほぼ合うとき（`CardBills.countsAll`）だけ。三井住友の 1 通の確定には
  Amazonマスターの分も入っているので、2 枚で 1 通として見る（`isAccounted`・`sharing`）
- **カードの支払い方（クレジット・デビット・プリペイド・三井住友・Amazon）は `BillingRules.typeOf` で読む**。名前の文字
  （「デビット」など）で判定しない（名前は自由に変えられる。`CardType.ofName` は設定が無いときの既定だけ。`architecture_test`）
- **デビット**: `foldedDebitKeys` は「残高から引いた額の台帳」（`debit_ledger.dart`）。「この明細は引いたか」の印として読まない。
  いまの残高 ＝ `currentBalance` ＋ 台帳の額 − デビットの利用（どちらも残高を入力したあとのもの。時刻があれば時刻で比べる）。
  「記録のみ」の行は引かない。同じ内容の 2 件目からは `#2`。`debit_ledger_invariant_test`
  台帳の行があるのは、いまデビットのカードだけ（支払い方を変えるときは必ず `changeCardType`。行を残高へ移して消し、
  その利用は請求で引く。⚠️ もう引いた請求・額の合っている確定に紛れさせない＝`_keepAmazonOpen`。紛れると、どこからも引かれない）。
  引いたあとで明細がなくなった利用（以前の版のデータ）は、行に `~` を付けて残す（使ったお金を残高に戻さない・また出てきても引かない）。
  クレジットの頃の請求で数えた利用は台帳に載せず、どの請求で数えたかの印で表す（`isCountedInBill`。まだ引いていない利用を台帳に載せると、
  その確定がなくなったときに、どこからも引かれない）
  **銀行の確定の行は、デビットのカードでも請求**（利用として残高から引かない。どちらも `BillingRules.isDebitUse`）
- **デビットで払う定期・ローン・頭金は、利用の行（同じカード・同じ額・5 日以内）と 1 対 1 で対応させる**（`_debitDuesIn`。両方を数えない）。
  処理したときは何を処理したかを `settledAt` に残す（いまの設定から推定し直すと、消した・変えたあとで届いた明細をもう一度引く）。
  メールと手入力の置き換えも 1 通につき 1 件（`reconcile.dart`）
- 残高を一度も入力していない人は、残高を動かし始めた月から数える（`balanceStartedAt`・`HouseholdData.countedFrom`）。
  「入力した時刻の記録が無い以前のデータ」と混ぜない
- カレンダーの引き落としも予想と同じ額・日付（`cardPaymentSummaryOnDay`）。ただし予想のゲートは使わない。
  押したときの明細は `cardBillDetailOnDay`（同じ請求から作り、合計は額と一致する。乱数のデータで確かめている）
- **財布の現金は口座の予想に入れない**（`forecastStart` は口座の残高だけ）。財布は記録・表示だけ。
  ATM の引き出しは口座から引いて財布に足す（`movedToWallet`。以前の版の引き出しは動かしていないので戻さない）
- **定期支払いの開始月・終了月**（`Subscription.startMonth`＝最初の利用月。null は以前のデータで、どの月にも載せる。
  `endMonth`＝最後の利用月で、その月は含む。null は続いている）。終わったものは消さずに「終了」で一覧に残す。判定は `isUsedIn` 1 か所。口座振替・手動払いは利用した月に、カード払いは翌月に口座から落ちる。
  支出・予想・確認待ちで同じ判定を使う（カレンダーは定期を出していない）
- 引き落としは「**n 月の引き落とし＝n-1 月の利用ぶん**」。
  ただし頭金・予定支出など **一度きりの出費は月ズレさせず、日付どおりの月に引く**（`oneTimeExpensesIn`）
- 締め日が月末以外のカードは `cardClosingPeriodOf` で締め期間ごとに集計する。分割の初回・カード払いの頭金も、使った日が入る請求の月
  （`BillingRules.payMonthOf`）に落とす（2026-12-23 まで、いつも利用の翌月に入れていて 1 か月早かった）。利用月の支出（①）は暦の月のまま
- **分割払い・カード払いのローン/頭金は、そのカードの請求に合算する**（独立スライスにしない）。
  独立させると引き落とし日が根拠のない日付になり、カードごとの引き落としとズレる
- 口座払いのローンは 1 本ずつ独立したスライス（返済日が個別のため）。日付・処理済み・行のキーは **ローンの ID** で決める
  （名前で探さない。同じ名前のローンが 2 本・カードと同じ名前のローンで、額と日付が混ざる。`test/same_name_loan_test.dart`）
- 分割払いにした買い物は **もとの明細の ID** で見分ける（`Installment.sourceIds`。判定は `InstallmentSources` 1 か所）。
  カード・額・日付が同じだけで同じ買い物とみなさない（同じ日に同じ額の買い物が 2 件あると、分割にしていない方が消える）
  変えられる明細は `canConvertToInstallment` 1 か所（記録のみ・銀行の引落確定は不可。同じ買い物を 2 回数える）
- 銀行の引落確定（`PaymentSource.bank`）が正本。確定済みの月は分割などを足さない
- Gmail 取り込みは **自動明細の作り直し方式**。1 件でも取得に失敗したら反映しない（`lastFetchFailures`）
  同じメールの明細は ID・並び順を引き継ぎ、中身が同じなら保存しない（`transact(skipIfSame: true)`）。⚠️ ID を振り直すと、
  定期の取得のたびに「この端末での変更」になり、触っていない端末どうしが競合する（`test/gmail_no_change_test.dart`）
- 作り直しで消えたり戻ったりしないための記録:
  `deletedSourceIds` / `deletedDupKeys`（削除した明細を復活させない）、
  `convertedSourceIds`（分割に移した明細をカードに戻さない）、
  `paymentNotes`（手書きの利用先メモを貼り直す）、
  `amazonCardOverrides`（Amazon 明細の付け替え）、`cardAliases`（銀行表記のカード名をまとめる）
- Amazon 明細は既定で Amazonマスター として計上。別のカードへ付け替えられる。
  付け替え先に同日・同額の明細があれば `infoOnly`（記録のみ）にする
- 既定のカードは `kSeedCardPaymentDays` を **初回起動時だけ** 書き込む。コードに焼き付けない。
  `importJson` は **置き換え**（マージすると別端末で消したものが復活する）
- **計算を直しても、既に作られた行は消えない。** 起動時・取り込み時に自己修復する処理を入れること。
  自己修復は `repairData()` の 1 か所（読込と `importJson` の両方が通る。中身は `lib/domain/household/repair.dart`）。
  何度走らせても同じ結果にし、失った情報（予定の ID など）を推測で作らない
- **読込の途中で保存しない**（保存する値はその瞬間の全項目。読み終える前に保存すると、まだ読んでいない残高などを
  空の値で端末に書く。2026-12-18 に ID の振り直しで踏んだ）。直したもの・初回の書き込みは印を付け、読み終えてから 1 回保存する
- 保存（`saveData`）はカードの引落日・締め日も毎回書く。`importJson` は保存の完了を待つ（`Future`）
- **保存は全部そろったときだけ有効**: 一時保存（`saved_pending_write`）→ 全キー → 一時保存を消す。取り込みは先に
  復旧点（`saved_restore_point`）を書く。どちらも書けなければ既存のキーを上書きしない。起動時に残っていれば整った状態へ戻す。
  項目を足すときは `HouseholdState` と `HouseholdCodec` の 4 つの形（保存・読込・書き出し・取り込み）に足す
  （足し忘れると `test/domain/household_codec_test.dart` が落ちる）
- 保存が整っていない間（`uploadsBlocked`）は、ドライブへの保存・自動バックアップをしない。取り込みと診断は使える
- **取り込み中（`dataLocked`）は家計データの変更を受け付けない**（受け付けてから失敗の巻き戻しで消すと、入力が黙って消える）。
  `HouseholdSession` の保存する公開メソッドは先頭で `ensureEditable()`（付け忘れると `architecture_test` が落ちる。Repository は取引が断る）。自動の処理は `runWhenEditable` で
  終わるまで待つ。待つ前に求めた判定は、取り込みで中身が変わったら使わない（`_dataGeneration` を比べてやり直す）。
  待っている間に外へ作ったもの（カレンダーの予定）は、取り込んだ中身でも要るかを判定してから記録し、要らなければ消す
  画面は `DataLockOverlay` が覆い、背後からフォーカスも外す（タップだけ止めると Enter で押せる）。
  ドライブの取り込みは取得の前から鍵を持つ（`runWithDataLock`）
- **編集・保存できるのは 1 つのタブだけ**（`lib/data/stores/tab_coordinator.dart`。Phase 6a）。端末の保存に付けた印（`saved_store_revision`）を
  読込のときと保存のたびに書き、保存・復旧点・書き戻しの直前に「自分の知っている印か」を確かめる。違えば書かずに `TabTakenOverException`。
  引き継がれたタブは取り込みと同じ鍵を持ったままにして止める（「このタブで続ける」で読み直す）。⚠️ 端末の保存を書く経路を足すときは
  `tabs.exclusive` と `ensureOwned` を通す。「いまの値」は `readNow` で読む（SharedPreferences の写しには、ほかのタブの変更が出ない）
- **家計データのキーを書く入口は `saveData` だけ**（カード設定も含む）。SharedPreferences に直接書くと保存の列を飛ばして、
  古い値で上書きされる。保存・削除の戻り値 false も失敗として扱う（`_checked`）
- 変更時刻・同期の基準時刻は `issueStamp()`（必ず増える）。発行するのは編集のときだけ、**書くのは毎回**（保存のやり直しで抜くと、
  再起動後に未同期の変更が「同期済み」に見える）。Drive の取り込みは、取り込みを始める前の時刻までを同期済みにする
- ドライブ同期は「新しい方で黙って上書き」しない。両方変わっていたら選ばせる（`decideByChange`）。マージもしない。
  どちらが変わったかは **時刻では決めない**（端末の時計は信用できない）: ドライブの版の ID・系譜（`lib/domain/sync/drive_lineage.dart`）・
  中身のハッシュ（`HouseholdSession.contentHash`）で決める。書く経路は `DriveSync.pushNow` だけ（書く直前の判定と、書いた後の確認を通る）
  ⚠️ **この端末に保存できていない変更は送らない**（開き直すと変更は消えていて、古い中身でドライブを上書きする）。送ってよいかは、
  通信を待った後にも確かめる。同期の記録は `putOwnedValue`（別のタブが引き受けていたら書けない）で書く
- **自動の更新・同期を始めるのは `SyncCoordinator`（`lib/app/sync/sync_coordinator.dart`）だけ**（`architecture_test`）。画面にタイマー・復帰の処理を書かない。
  状態は `syncStatusProvider`、表示は `lib/ui/features/sync/`。守ること: 同じ種類は 1 本だけ／見えていない・オフライン・別のタブが引き受けている間は動かない／
  失敗は倍々で待つ／連携切れは自動で繰り返さない／**裏の処理でページを移動しない**（連携の更新はページごと移動する。`mayLeavePage`）
  ⚠️ 読み直す・ページを移動する処理は、その前に `HouseholdStore.hasUnsaved`（保存できていない変更があるか）を見る。あれば本人に決めてもらう
- **ホームの項目を足したら** `HomeSection`（`lib/app/home_layout.dart`。名前は端末に保存しているので変えない）と既定の並びに足す。
  警告（残高不足・保存・同期・見込みに関わる確認待ち）は並びに入れず、いつも上に出す（隠せないように）
- **動作の記録**（`EventLog`＝`lib/app/event_log.dart`。端末だけ・`local_event_log`）には、種類・結果・時刻・件数だけを残す。
  文字を渡す口を作らない（エラーの文・金額・名前・メールの中身を入れない）
- 入力・確認の画面（根の画面の上に開いているもの全部）が開いている間は、ドライブの自動の取り込みを待つ。**見るだけの画面は `viewRoute` で開く**
  （`lib/ui/core/routes.dart`。入力欄・確認がある画面には使わない）
- **「元に戻す」**: ViewModel の操作を `ref.read(undoProvider.notifier).offer('◯◯を削除しました', () => repo.x())` で包む（`lib/app/undo.dart`）。
  操作の前後の差を逆向きに当てる（`lib/domain/household/household_change.dart`）ので、逆の操作を書かない。足したら `test/undo_operations_test.dart` の表にも足す。
  `HouseholdState` に項目を足したら `_parts` にも足す（足し忘れるとテストが落ちる）。取り込み・復元・ゴミ箱を空にする・カードをまとめる・
  勤務先の削除には使わず、実行の前に確認を出す。案内は SnackBar にしない（下から出るシートの後ろに隠れる。`lib/widgets/notice_host.dart`）
- **「買ったらどうなるか」の試算**（`lib/domain/simulation/spending_simulation.dart`）は、支払いを 1 つ足した見え方を同じ `HouseholdCalc` に渡す。
  試算だけの式を書かない・Repository を持たせない（どこにも書かない）
- **編集画面を足したら `EditCheck` を付ける**（`lib/widgets/edit_check.dart`。開くときに作り、保存の直前に `confirm`）。別のタブで変えたものを、
  開いたままの画面の古い値で黙って戻さないため。値を 1 つ書き直すダイアログは `EditCheck.value`。`test/edit_check_test.dart` の表にも足す
- 画面ロックは `LockGate`（`MaterialApp.builder` の中＝Navigator の上）。画面の中に置くと、開いているダイアログ・画面が隠れない
- 1 件ずつの行（`Workplace`・`BalanceEntry` など）に項目を足したら、`kRowFieldsAddedIn`（`lib/domain/household/newer_fields.dart`）にも足す。
  足さないと、公開中の版で開いて保存し直したときに消える（`test/domain/newer_fields_test.dart` が落ちる）

## Google 認証の落とし穴

- iOS（WebKit）では Google の JS ライブラリ（ポップアップ／FedCM）が動かない。
  `isPopupUnfriendly` のときはページ移動のリダイレクト方式（`lib/data/services/google/google_redirect_auth_web.dart`）
- `requestScopes` は失敗しても例外ではなく `false` を返すことがある。成功したときだけ return する
- ブラウザではリフレッシュトークンを発行できない。アクセストークン（約 1 時間）を保存して使い回す
- 連携の判定は **`isUsable`（実際に API を叩けるか）**。`isSignedIn` は iOS で永久に false なので使わない
- リダイレクト URI は `document.baseURI`（`https://subaru20060401.github.io/future-app/`）。
  Cloud Console の **「承認済みのリダイレクト URI」** 欄に登録する（「JavaScript 生成元」欄ではない）
- OAuth 同意画面は **「テスト」のまま**（`gmail.readonly` は制限付きスコープ）
- スコープを増やしたら: Cloud Console で API を有効化 → スコープを追加 → アプリで「連携し直す」

## Gmail API

- 1 分あたり 15,000 ユニット／ユーザー。list も get も 1 回 5 ユニット。
  並列で投げっぱなしにすると 403（Quota exceeded）で同期ごと落ちるので、30 回/秒に直列化している
- メールの解析は `lib/domain/gmail/mail_parser.dart` の `MailParser`（Gmail の型を知らない純粋な関数。「今」は外から渡す）。
  取得・キャッシュ・API は `lib/gmail_service.dart`
- 解析結果をメール ID ごとにキャッシュ（`GmailCacheEntry`）。
  **パーサーを変えたら `_cacheKey`（`gmail_service.dart`）のバージョンを上げ、前の番号を `_retiredCacheKeys` に足す**
  （古い解析結果が残るため。前の番号のキャッシュは読み込み時に消える）
- 通常の更新は先月 1 日から。過去 2 年分は設定から明示的に実行したときだけ
- 403 は原因が複数（スコープ不足／API 無効／クォータ）。エラー本文で切り分ける

## Gemini（シフト表の画像読み取り）

- `lib/gemini_client.dart`。本人の Google AI Studio の API キーでブラウザから直接呼ぶ
- 画面（`lib/ui/features/shifts/widgets/shift_image_import_screen.dart`）は読み取りの窓口 `shiftImageReaderProvider`
  （`lib/app/shift_image_reader.dart`。端末の中の読み取り＝`lib/data/services/ocr/`、Gemini）だけを通す。
  読み取り結果の検証・重複の判定は `lib/domain/shifts/`（`shift_image_import.dart`・`shift_calendar_ocr.dart`）
- キーは既定でメモリのみ。保存キーは `local_` 始まりで、書き出し・ドライブ同期・診断に含めない。URL に載せない
- 送るのは画像と名前・年月だけ。応答は `responseSchema` で JSON の形を決め、受け取ったあと自前でも検証し、
  確認画面を経てから登録する（拒否・途中終了なら 1 件も登録しない）
- **Google AI Plus などの契約は API には効かない**（プランの特典は AI Studio の画面内だけ。API キーの利用は別会計）
- ⚠️ **無料枠では送った内容が Google の改善に使われ、人が読むことがある。規約上、個人情報を送るべきでない。**
  シフト表には他のスタッフの名前が写るので、自分の行だけ切り抜いて送るのが安全。メール本文を送る機能は無料枠では作らない
- 請求先アカウントを紐づけると有料扱いになり、前払い残高が 0 円だと `402` で止まる（自動では無料枠に戻らない）。
  無料に戻すには Google Cloud でプロジェクトの課金を無効にする

## 未対応の課題

`docs/handoff.md` にまとめてある。作業を始める前に読むこと。
**2026-12 からの全面刷新（MVVM・自動同期・新機能）が進行中。作業を始める前に `docs/migration-progress.md` を読むこと。**
調査 `docs/architecture-survey.md`・設計 `docs/architecture-plan.md`・請求とデビット `docs/bill-and-debit-design.md`・確定との差額
`docs/bill-difference-proposal.md`・デザイン `docs/design-system.md`・
テスト方針 `docs/testing-strategy.md`・レビュー案内 `docs/review-handoff.md`。
2026-11 の再構築の文書は `docs/archive/2026-11-refactor/` に移した（履歴として残す）。

## Web 固有

- Service Worker は新ビルドを見つけたら即切り替える（`web/index.html`）。
  設定の最下部にビルド時刻と SHA を出している。「反映されない」はまずここを見る
- `MaterialApp.builder` の中で `context.watch` しない。
  データが変わるたびに全体が作り直され、SnackBar が取り残されてタブバーが浮く。`Selector` を使う
- ボトムシートは `showAppSheet`（高さの上限＋スクロール）を使う。素の `Column` だと下が選べなくなる
- ファイル保存は `download_file.dart`、リダイレクト認証は `data/services/google/google_redirect_auth.dart`
  （どちらも Web と端末で実装を切り替える条件付きインポート）

## 開発の約束

- **public リポジトリ。** 秘密情報・個人情報（メールアドレスなど）をコミットしない
- コメントは日本語。意図は 💡、罠は ⚠️ で書く
- お金の計算を変えたら必ずテストを足す
- テストは Windows でも全部流れる（CI の `windows`）。パスは `uri.pathSegments`・`Directory.systemTemp` を使い、`/` や `/tmp` を決め打ちしない。
  `testWidgets` の中で作った `ProviderContainer` は、終わりに自分で dispose する（`addTearDown` だと Flutter の版によって落ちる）。
  乱数の家計をたくさん計算するファイルには `@Timeout` を付ける
- 金額の計算を変えたら、手計算のテスト（期待値をコメントの計算から書く）を足す。
  `test/regression/` の記録は「その時点の出力」で正しさの根拠ではない。意図して変えたときだけ
  `--dart-define=UPDATE_SNAPSHOT=true`（乱数の家計の `parity_test` は `UPDATE_PARITY=true`）で記録し直し、変わった項目と理由をコミットに書く
- **推測で直さない。** 設定の「同期の診断」（`authDiagnostics` など）で実際の値を見てから直す。
  推測で直して外れたことが何度もある
- コミットメッセージは日本語で、何が起きていて・なぜそう直したかを書く
