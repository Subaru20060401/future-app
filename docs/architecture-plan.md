# アーキテクチャ刷新の設計（Phase 1）— 2026-12-18 案

状態: **確定（2026-12-18）**。GPT の設計レビュー（第 1 回）の指摘を §15 で検証し、採否を反映した。Q1〜Q12 はユーザーの回答で確定（§13）。
根拠は `docs/architecture-survey.md`（現在のコードの調査）と Flutter 公式の
App architecture ガイド（guide・recommendations・case study、2026-12-18 に確認）。

## 0. 目的と原則

1. **金額が静かに間違わない** — 既存の不変条件（§5）を 1 つも落とさない。お金の計算は 1 か所
2. **変更に強い** — 責任の範囲を小さく分け、依存の向きを一方向にし、それをテストで固定する
3. **テストしやすい** — 時計・保存先・Google の API を差し替えられる。ViewModel を Flutter なしで試せる
4. **データを壊さない** — 保存キーと JSON の形は後方互換。古いバックアップを読める
5. **やりすぎない** — 公式ガイドどおり use-case は必要なところだけ。ライブラリは最小限

## 1. 層と依存の向き

```
             ┌──────────── UI 層 ────────────┐
  View（Widget）→ ViewModel ─┬→ UseCase ─┐
                             └────────────┴→ Repository → Service（外部・端末）
                                     ↓              ↓
                                   Domain（純粋 Dart：モデル・規則・計算）
```

| 層 | 置き場所 | 持つもの | 持たないもの |
|---|---|---|---|
| View | `lib/ui/features/*/widgets/` | 表示・入力の受け取り・アニメーション・画面幅による配置 | 計算・保存・通信・`DateTime.now()` |
| ViewModel | `lib/ui/features/*/view_models/` | 画面の状態（Loading/Empty/Error/Data）、操作（Command）、表示用の変換 | 家計の規則（Domain に置く） |
| UseCase | `lib/domain/use_cases/` | 複数の Repository をまたぐ手順（取り込み・Gmail の反映・確認待ちの処理・シミュレーション）。**Repository の抽象（`lib/domain/repositories/`）にだけ依存する**（§15 A2） | 状態 |
| Domain | `lib/domain/` | モデル（不変。`copyWith` で作り直す）、家計の規則と計算（予想・締め日・給料・定期・分割/ローン・自由に使える金額・変化理由） | Flutter・Riverpod・外部 API・`DateTime.now()` |
| Repository | `lib/data/repositories/` | データの正本、整合性、保存・復元、キャッシュ、変更の通知、再試行 | 他の Repository への依存（公式の原則。下の Store は Repository ではない） |
| Store | `lib/data/stores/household_store.dart` | **家計データ全体の単一の正本**（書き換えは取引だけ。写しに書いて、終わったら差し替える）、保存の直列化・一時保存・復旧点、取り込みの鍵、自己修復、取引の記録（Undo 用） | 業務の判断 |
| Service | `lib/data/services/` | 外部との通信だけ（Gmail・Drive・Calendar・Gemini・端末の保存・通知・ライフサイクル・通信状態・タブ間の鍵） | 状態 |

💡 **公式ガイドとの違い（意図的）**: 家計データは「1 回の保存で全キーがそろう」「取り込み中は全体を止める」が必要なので、
保存と鍵は 1 か所（Store）にまとめる。機能ごとの Repository は Store の取引を使う窓口で、互いには依存しない。
Store は公式ガイドでいう「ローカルのデータベース」にあたる（Repository の下に置く共有のデータ源）。

依存の向きは `test/architecture_test.dart` で固定する（Phase 2 で足す）:
- `lib/domain/**` は `dart:*` と `lib/domain/**` だけを import（Flutter・Riverpod・data・ui は不可）。`DateTime.now()` を読まない
- `lib/data/services/**` は domain・repositories・ui を import しない（通信の結果は生の型か DTO で返す）
- `lib/data/repositories/**` は ui を import しない。Repository どうしで import しない
- `lib/ui/**` は services を直接 import しない（ViewModel → Repository/UseCase 経由）
- View（`widgets/`）は Repository・UseCase・Store を import しない

## 2. 状態管理: Provider＋ChangeNotifier と Riverpod の比較

| 観点 | Provider＋ChangeNotifier（今） | Riverpod 3（flutter_riverpod 3.5.0、コード生成なし） |
|---|---|---|
| 非同期 | 自分で bool とエラーを持つ | `AsyncNotifier`/`FutureProvider` が読み込み中・エラー・値を持つ |
| 自動同期 | タイマー・リスナーの解除を手で書く（今は解除漏れ `main.dart:218,231`） | `ref.onDispose` で必ず解除。ライフサイクル・通信状態・日付も Provider にでき、それを見て同期の Provider が動く |
| 不要な再描画 | `Selector` を各所に書く。予想の結果を共有するには自前のキャッシュが要る | `ref.watch(p.select(...))`。派生 Provider（予想）は依存が変わったときだけ 1 回計算し、全画面で共有 |
| 依存関係 | `ProxyProvider` の連鎖（依存が多いと読みにくい）。`BuildContext` が要る | Provider どうしが `ref` で依存。BuildContext 不要。循環はエラーで分かる |
| テスト | ViewModel をコンストラクタ注入で試せる。画面は `MultiProvider` で差し替え | `ProviderContainer(overrides: [...])` で偽物に差し替え。純 Dart のテストで済む |
| 保守性 | Flutter 公式の例が使う。シンプル | 状態が「どこで作られ・何に依存するか」が宣言で読める。AI が続けて開発しても依存が崩れにくい |
| 移行の費用・リスク | 低い（今のまま） | 中。`ProviderScope` を根に置き、既存の AppState を Provider で包んで**画面ごとに移す**（一度に全部変えない） |
| ライブラリ | provider（既存） | flutter_riverpod 1 つ（riverpod_generator・build_runner は使わない） |

**採用案: Riverpod 3（コード生成なし）**。理由:
1. 今回の中心である自動同期（ライフサイクル・通信状態・日付・タイマー・バックオフ・単一実行）を、解除漏れなく宣言的に書ける
2. 予想を全画面で 1 回だけ計算して共有でき、今の「1 回の描画で 6 回計算」を構造で無くせる
3. Store・Service・時計を `overrides` で偽物にでき、ViewModel・同期のテストが Flutter なしで書ける

採用しない場合の案（Provider 継続）でも MVVM は可能。その場合は予想のキャッシュ・タイマーの管理を自前で書く。
⚠️ 公式ガイドは ChangeNotifier と provider を例に使う（「条件付きの推奨・好みで選んでよい」）。Riverpod はそこから外れる点をレビューで判断してほしい。

ViewModel の形: `Notifier<XxxState>`（同期の状態）または `AsyncNotifier`。状態は不変のクラス。操作は Command（実行中・失敗・完了を持つ小さなクラス）。

## 3. ディレクトリ構成（案）

```
lib/
  main.dart                       起動（ProviderScope・初期化だけ）
  app/
    app.dart                      MaterialApp・テーマ・タブの骨組み（AppShell）
    providers.dart                Service・Store・Repository の結線（DI）
    startup.dart                  起動の手順（読み込み → 鍵の確認 → 同期の開始）
  domain/                         純粋 Dart
    models/                       モデルと JSON（今の lib/models を移す。不変）
    household/household_data.dart 家計データ全体の読み取り専用の見え方（計算が読む）
    rules/                        日付・休日・締め日・請求の月・給料・定期・分割/ローン（今の finance/billing_dates・japanese_holidays）
    forecast/                     ForecastEngine（予想の行・月・最低残高・不足日）・自由に使える金額・変化理由・シミュレーション
    pending/                      確認待ちの判定（引き落とし・給料・予定入金）
    expense/                      利用月の支出・年間支出・内訳
    gmail/                        メールの解析・明細の照合（reconcile）
    repositories/                 Repository の抽象（interface）。実装は lib/data/repositories（§15 A2）
    use_cases/                    複数の Repository をまたぐ手順（抽象にだけ依存）
  data/
    stores/household_store.dart   単一の正本・保存列・一時保存・復旧点・鍵・自己修復・取引の記録
    repositories/                 shift・workplace・payment（カード明細・別名・Amazon）・installment・subscription・loan・
                                  balance（残高・履歴・確認待ちの処理）・planned（予定入金/支出）・event_todo・settings・
                                  gmail_sync・drive_sync・calendar_sync・sync_status・device_preferences
    services/
      storage/                    key_value_store（SharedPreferences。false も失敗）・backup_file
      google/                     google_auth（トークン）・gmail_api・drive_api・calendar_api
      gemini/ notification/ platform/（lifecycle・connectivity・tab_lock・clock）
  ui/
    core/                         デザインシステム（theme・tokens・components）— 今の lib/ui を移す
    features/
      home/ forecast/ notices/ calendar/ todo/ payments/（cards・installments・subscriptions・loans・atm）/
      settings/（google・cards・workplaces・backup・display・security・diagnostics）/ history/ trend/ balance_history/
      workplaces/ events/ shift_import/ lock/ sync_status/ simulation/ home_layout/
        view_models/  widgets/
```

名前は公式の推奨どおり `XxxScreen`・`XxxViewModel`・`XxxRepository`・`XxxService`。共有の部品は `ui/core/`。

## 4. 主な部品

### 4.1 HouseholdData と HouseholdStore（データの正本）
- `HouseholdData`: 家計データ全体の~~不変スナップショット（構造共有）~~ → **読み取り専用の見え方**（4-7 の判断。下の「Phase 4-7 の判断」）。
  保存キーとの対応表を持ち、`_persistedValues` と同じ形に書き出す（キー・JSON の形は変えない）
- `HouseholdStore`:
  - `HouseholdData current` と `Stream<HouseholdData>`／`revision`（データが変わったときだけ増える）
  - `transact(label, (data) => newData, {UndoRecord? undo})` — 取り込み中なら始める前に断る（今の `_ensureEditable`）。
    同期区間で置き換えて通知し、保存を列に並べる
  - 保存: 今の「一時保存 → 全キー → 一時保存を消す」「復旧点」「直列化・まとめ」「false も失敗」をそのまま移す。
    ⚠️ **今回は全量保存（今の方式）を変えない**（§15 S1）。変わったキーだけを書く方式は、Phase 9 の性能測定のあとに
    独立した工程として検討する（未完了の一時記録を上書きしない・削除キーを戻す・連続失敗などを全量と同等以上と証明できたときだけ）
  - 取り込み: `runWithLock`（今の `DataLock`・`_dataGeneration`）、`importJson` は置き換え、自己修復（`repairData`）を通す
  - Undo のための取引の記録（§9.4）
- **Phase 4-4 で作った形**（2026-12-18）: 保存の仕組みだけを先に移した。`HouseholdStore`（窓口・保存の状態・変更時刻）が
  `PersistenceEngine`（一時保存・保存の列・復旧点）・`StartupRecovery`（起動時の回復と読み取り口）・`ImportGate`（取り込みの鍵と世代）をつなぐ。
  端末の保存は `KeyValueStore`（`lib/data/services`）だけを通る。家計データ・保存する値の作成（`_persistedValues`）・`transact` は
  まだ無く、AppState が持つ（4-6・4-7）。§15 A1 の `TabCoordinator` は Phase 6、`UndoJournal` は Phase 7
- **Phase 4-5a で作った形**（2026-12-18）: メールの解析を `domain/gmail` へ。`MailParser(now)` は Gmail の型を知らず、
  1 通のメールを `MailText`（件名・スニペット・本文（読むときだけ）・受信日時）で受け取る。Gmail の `Message` から `MailText` を作るのは
  Service 側。明細の照合（reconcile）は 4-6f で `lib/domain/gmail/reconcile.dart` へ移した
- **Phase 4-5b で作った形**（2026-12-18）: `lib/data/services/google/` に `GoogleAuthService`（認証）と `GmailApiService`（Gmail API の
  呼び出し・ペース配分）。`GmailService.instance` は窓口として残り、取得の組み立て（どのメールを取り、どう解析し、取りこぼしをどう数えるか）と
  解析キャッシュを持つ。これは `GmailSyncRepository` になる（Service は通信だけ、という §1 の分け方に合わせる）。
  ⚠️ 4-6f で見直し: 取得の組み立てとキャッシュの移動は **Phase 6（自動同期）へ回した**。窓口の形が自動同期の決まり
  （1 回だけ走る・待ち時間・古い結果を捨てる・複数タブ）で決まるので、先に形を作ると Phase 6 で作り直しになるため。
  家計データの反映（作り直し）は 4-6f で `CardRepository.reconcilePayments` にした（家計データを変える入口は Repository だけ、は 4-6 で満たす）
- **Phase 4-6a で作った形**（2026-12-18）: 家計データの正本 `HouseholdState`（`lib/domain/household`。全 49 項目）を Store が持ち、
  保存キー・読込・書き出しの形は `HouseholdCodec` 1 か所にした。Store は `revision` と `transact(label, (tx) => ...)` を持つ
  （取り込み中は始める前に断る・何も変えなければ `tx.unchanged()`・変えたら保存の列と通知）。**正本はまだ書き換えられる入れ物**で、
  不変のスナップショット（構造共有）にするかは 4-7 で決める（`docs/migration-progress.md` の 4-6 の記録）→ 4-7 で不変にしないと決めた（下）
- 機能ごとの Repository は Store を受け取り、`transact` で自分のデータだけを変える。
  カード名の変更のように複数のコレクションにまたがるものは、Card の Repository が 1 回の取引で行う
- **Phase 4-6b〜4-6e で作った Repository**（2026-12-18）: `ShiftRepository`（シフト・勤務先）・`CalendarItemRepository`（予定・やること）・
  `CardRepository`（カード・明細）・`CommitmentRepository`（分割・定期・ローン・予定支出）・
  `BalanceRepository`（残高・財布・ATM・入出金の履歴・入金・確認待ちの処理・給料と予定入金の受け取り・実給料）・
  `BudgetRepository`（予算・目標）。実装は `XxxRepositoryLocal`。
  外部への副作用（カレンダー）は Repository でしない（消したもの・作り直すものを返し、AppState が行う）。
  予定支出の「払った」（残高から引く）とその取り消しは、確認待ちと同じ ID・同じ取引で処理するため `BalanceRepository`（4-6e）に置く。
  分割の規則（最低金額・手数料無料・金利）は `lib/domain/rules/installment_rules.dart`（画面の見込みと保存が同じ規則を使う）
- **Phase 4-6f**（2026-12-18）: Gmail の作り直しの照合を `lib/domain/gmail/reconcile.dart`（`reconcileMailPayments`。中身は以前のまま）へ、
  反映を `CardRepository.reconcilePayments`（1 回の取引）へ。シフトの CSV の読み取り・給料の設定の推定・反映を
  `lib/domain/shifts/shift_csv.dart` へ、反映を `ShiftRepository.importShiftsCsv` へ。カレンダーへ書き出した予定の ID・
  給料日と残高不足の予定の記録・自動書き出しの ON/OFF を `CalendarItemRepository` へ（作った予定を消すかは戻り値を見て呼び出し側）。
  これで家計データを変える入口は Repository の取引だけになった。`saveData` を直接呼ぶのは AppState の読込・取り込み・保存のやり直しだけ
  （`architecture_test` で固定）
- ⚠️ **2026-12-23 変更（GPT 第 2 回レビュー A1・A2）: モデルを不変にし、取引は写しに書いてから差し替える。** 起動の段階（`StartupPhase`）と
  バックアップの検証（`backup_format.dart`）も足した。理由は `docs/migration-progress.md` の「GPT 第 2 回レビューの対応」。次の項は当時の記録
- **Phase 4-7 の判断**（2026-12-18）: **モデルを不変にしない（不採用）**。理由と代わりの守りは `docs/migration-progress.md` の 4-7。
  要点: 不変を求めた用途（Undo・シミュレーション・変化の検出）は不変なしで満たせる（Undo は逆の操作＝§9.4、シミュレーションは
  見え方に仮の明細を足したリストを渡す、変化は `revision`）。一方、そのもの（identical）で「まだデータにあるか」を見ている所
  （カレンダーの予定 ID・取り消し）の意味が変わり、静かな不具合を作る危険が大きい。書き換えは取引の中だけ（画面は関数で渡す）、
  計算は書き換えない（差分テストで確かめる）、で守る
- **Phase 4-8 の仕上げ**（2026-12-18）: AppState に残っていた表示用の計算（入出金の一覧・未登録のカード名・直近の予定・
  シフトの定型・勤務先からシフトを作る）を `HouseholdCalc`・`IncomeCalc` へ移した（見え方に予定 `events` と入出金の履歴
  `balanceHistory` を足した）。これで AppState は「家計データの転送・Repository と計算への委譲・外部への副作用の段取り・
  端末の設定・同期とバックアップ・読込と取り込み」だけになった。残りの行き先は `docs/migration-progress.md` の 4-8 の表

- **Phase 5-8 の形**（2026-12-23）: AppState と provider パッケージを外した。家計の部品は `HouseholdSession`（`lib/app`）が 1 つずつ作り、
  `main.dart` が根の `ProviderScope` で渡す。上の 4-4〜4-8 で「AppState が持つ・行う」と書いた残りは、読込・取り込み・保存のやり直し＝
  `HouseholdSession`、カレンダーへの書き出し＝`CalendarExport`、端末の設定＝`DeviceSettingsStore`、ドライブ同期の記録＝`DriveSyncRecord`、
  自動バックアップ＝`AutoBackup` に移った。テストは `HouseholdHarness`（`test/support`。転送だけ）から同じ期待値で使う

### 4.2 Domain の計算
- `ForecastEngine(HouseholdData data, DateTime today)` — 今の `_forecastLinesOf` とその材料（`drawBreakdownOf`・`cardBillAmountOf`・
  `subscriptionDrawsIn`・給料・ローン・予定・PayPay・銀行確定の請求の月）を純粋関数として移す。
  **予想・最低残高・不足日・自由に使える金額・変化理由・シミュレーション・カレンダーの引き落としは全部これを使う**
- 移すときは、今の AppState とこのエンジンを同じデータで並べて実行し、結果が一致することを確かめる（差分テスト。§11）
- **Phase 4-3 で作った形**（2026-12-18）: `HouseholdCalc(HouseholdData, now)` が 5 つの計算のクラスを組み立てる入口。
  `BillingRules`（請求の月・引落日・締め期間・カード名）→ `IncomeCalc`（給料・給料日・予定入金・PayPay）・
  `ExpenseCalc`（利用月の支出。BillingRules を使う）→ `ForecastEngine`（予想と材料。前の 3 つを使う）→
  `PendingQueue`（確認待ち。全部を使う）。依存は一方向で、循環しない
  - 記録のキー（受け取り済み・払い済み）は `domain/household/keys.dart`、確認待ちの ID は `domain/pending/draw_ids.dart`、
    日付の文字列は `domain/rules/date_keys.dart`（intl の DateFormat と同じ形。テストで固定）
  - 支出の内訳は色を持たず種類（`ExpenseKind`）を返す。色は画面側（`card_styles.dart` の `expenseColorValueOf`）
  - 「今」は計算 1 回につき 1 つ（`HouseholdCalc` を作るときに渡す）。以前は 1 回の計算の中で何度も時計を読んでいた

### 4.3 ViewModel
- 画面ごとに 1 つ（公式どおり View と 1 対 1）。データは Repository の Provider と、派生の Provider（予想など）から受け取る
- `forecastProvider` は `(household.revision, today)` が変わったときだけ計算し、全画面で共有する

### 4.4 時計
- `clockProvider`（`DateTime Function()`）と `todayProvider`（日付が変わると更新）。画面の `DateTime.now()` を全部置き換える

## 5. 守る不変条件と、移したあとの置き場所

| 不変条件（CLAUDE.md） | 今 | 移したあと |
|---|---|---|
| 二重計上ゲート（残高を書いた日より後だけ予想に入れる） | `_forecastInclude` | `ForecastEngine.forecastInclude`（4-3 で移した） |
| 予想の式は 1 か所・行は実際の日付の月 | `_forecastLinesOf` | `ForecastEngine._forecastLinesOf`（4-3 で移した） |
| 銀行確定が正本・請求の月は `billMonthOf` だけ | AppState | `BillingRules.billMonthOf`（`domain/rules/billing_rules.dart`。4-3 で移した） |
| 締め期間・月をまたぐ引落・休日/年末年始 | finance＋AppState | `domain/rules`（`billing_dates.dart`＋`BillingRules`。4-3 で移した） |
| 分割・カード払いのローン/頭金はカードの請求に合算 | `_expenseItemsOf` | `ExpenseCalc.expenseItemsOf`（`domain/expense`。4-3 で移した） |
| 財布は予想に入れない・ATM は口座→財布 | `forecastStart`・`addWithdrawal` | `ForecastEngine.forecastStart`（4-3 で移した）・`BalanceRepository` |
| 定期の開始月（＋今回の終了月） | `Subscription.isUsedIn` | `domain/models`（同じ判定 1 か所） |
| 日付が過ぎた支払い・入金は確認待ち・処理済みは予想から外す | `pendingDraws`・`dueSalaries` | `PendingQueue`（`domain/pending`。4-3 で移した。ID は `draw_ids.dart`） |
| 確認待ちは二重に引かない | `applyDraw`・`skipDraw` | `BalanceRepository`（判定は Store の取引の中） |
| 取り込み中は変更を断る・自動の処理は待つ | `DataLock`・`runWhenEditable` | `HouseholdStore`（4-4 で `ImportGate` に移した） |
| 保存は全部そろったときだけ有効・false も失敗 | `_writeValues`・`_checked` | `HouseholdStore`＋`KeyValueStore`（4-4 で `PersistenceEngine`・`StartupRecovery`・`KeyValueStore` に移した） |
| 家計データのキーを書く入口は 1 つ | `saveData` | `HouseholdStore.transact` だけ（Repository も直接書かない） |
| 自己修復は 1 か所・何度走らせても同じ | `repairData` | `domain/household/repair.dart`（4-4 で移した。差し替える前の新しい入れ物に当てる） |
| 読込の途中で保存しない（読み終える前の中身で端末を上書きしない） | `_loadDataInner` | 読み終えてから 1 回だけ保存（4-4 で直した。4-6 以降は Store の起動処理） |
| Gmail の作り直し・1 件でも失敗したら反映しない・削除した明細を復活させない | `reconcilePayments` | `domain/gmail/reconcile`＋`CardRepository.reconcilePayments`（4-6f）。取得の組み立ては Phase 6 で `GmailSyncRepository` |
| カレンダーの予定を二重に作らない | `_recordSpecialEvent`・`_dataGeneration` | `CalendarSyncRepository` |
| ドライブは勝手に上書き・マージしない | `decideSyncState` | `DriveSyncRepository`（同じ純粋関数） |
| 変更時刻は必ず増える | `issueStamp` | `HouseholdStore`（4-4 で移した） |

各行に対応する既存テストはそのまま残し、移した先の部品を直接試すテストを足す。

## 6. 自動更新・自動同期

### 6.1 `SyncCoordinator`（アプリ全体に 1 つ）
きっかけ（すべて Provider として受け取る）:

| きっかけ | 何をするか |
|---|---|
| 起動・開き直し | 読み込みが終わってから: ドライブの判定 → Gmail → カレンダー（今と同じ順） |
| バックグラウンドから復帰・タブの再表示（`AppLifecycleListener`。Web は visibilitychange） | 前回から間隔より長く空いていれば、すぐ確認 |
| 通信の復旧（Web: `online` イベント。端末アプリ: 失敗時の再試行で代用） | 失敗して待っていたものをすぐ再試行 |
| データの変更（Store の `revision` が増えた。**画面だけの通知では動かない**） | 15 秒まとめてからドライブへ保存（競合時は上げない） |
| 日付が変わった（次の 0 時にタイマー） | `todayProvider` を更新 → 予想・確認待ち・カレンダーを計算し直す。月・年の替わりも同じ |
| 表示中の定期確認 | Gmail 5 分ごと・ドライブ 2 分ごと。**非表示中は止める** |

間隔の根拠:
- Gmail: 1 回の確認は一覧の取得が 3 種類（利用・入金・PayPay）で約 15〜40 単位（解析済みはキャッシュ）。
  5 分ごとで 1 時間に約 500 単位。上限（1 分 15,000 単位／人）に対して十分小さい。新しいメールが無ければ本文は取らない
- ドライブ: 今は確認のたびに全データ（約 670KB）を落とす（調査 B-4）。**ファイルの付加情報（appProperties: 更新時刻・端末名）だけで
  判定し、変わっていたときだけ本文を取る**ように変える。これで 2 分ごとでも 1 回あたり数百バイト。
  付加情報の無い古いファイルは、最初の 1 回だけ本文を読む（次の書き込みで付加情報が付く）
- 電池: 非表示中はタイマーを止め、表示されたら必要なものだけ取り直す

### 6.2 安全のための決まり
| 要件 | 方法 |
|---|---|
| 同じ通信の重複実行 | 種類ごとに 1 本だけ（実行中に頼まれたら、終わってから 1 回だけやり直す） |
| 同期どうしの競合 | ドライブの取り込みは Store の鍵の中。Gmail・カレンダーの反映は鍵が外れるまで待つ（今の `runWhenEditable`） |
| 連続操作 | データ変更→ドライブ保存は 15 秒のデバウンス |
| 失敗時 | 指数バックオフ（1→2→4→…最大 30 分、ゆらぎあり）。成功で戻す |
| API 制限 | Gmail は今の直列化（30 回/秒）を残す。429/403(クォータ) はバックオフを長く |
| オフライン | 端末の保存は通常どおり。同期は待機し、復旧で再開。表示は「オフライン（端末には保存済み）」 |
| 同期中の変更 | ドライブ取り込み中は編集を止める（今の鍵）。Gmail の結果は取得開始時の世代と比べ、取り込みで中身が変わっていたらやり直す |
| 古い通信結果での上書き | 結果に「開始時の Store の世代」を付け、反映時に違えば捨てて再実行 |
| 複数タブ（Web） | **保存そのものを排他する**（§15 S2）。編集できるタブは 1 つ（編集の権利）、保存の直前に永続化済みのリビジョンを確かめ、古い状態からは上書きしない。他のタブは保存の完了の印（リビジョン）が変わったときだけ読み直す。同期も編集の権利を持つタブだけ |
| 無限ループ | ドライブからの取り込みは「同期済み」として扱い、保存の予約をしない。カレンダーの記録は内容が同じなら取引を作らない |
| タイマー・リスナーの破棄 | すべて Provider の `ref.onDispose` で解除 |
| 不要な再描画 | 同期の状態は専用の Provider。家計データの Provider とは分ける |
| 認証切れ | 自動の処理は**画面を出さない**（今の `ensureAccess` の静かな復帰だけ）。本人の操作が要るなら「再連携が必要」にして自動の再試行を止める |

### 6.3 更新ボタン
通常の画面の更新ボタン（ホーム・支払いの ↻、メールの取得結果の ↻）は外す。設定の「同期」にまとめる:
手動更新・再試行・過去 2 年分のメール取得・Google 再連携・同期状態の詳細と診断。

## 7. 同期状態の表示

`SyncStatus`（Repository が持つ不変の状態）:
- 端末の保存: 保存済み／保存中／失敗（`StorageIssue`）／整っていない
- Gmail: 最終成功の日時・実行中・一部失敗（取れなかった件数）・失敗の種類（通信・認証・クォータ）
- ドライブ: 同期済み（日時）・未同期の変更あり・競合（選択が必要）・失敗
- Google 連携: 有効／再連携が必要
- 通信: オンライン／オフライン

表示: アプリバーに小さな印と短い文（例「10:42 に更新」「オフライン」）。**3 つすべて成功したときだけ「最新」**と言い、
一部だけ成功なら成功したものと失敗したものを分けて出す。印を押すと詳細（チャネルごとの最終成功・失敗の理由・次の再試行・再試行ボタン）。
競合・再連携・保存の失敗は §10 の「警告の枠」に出す（ホームの並びで隠せない）。

## 8. データの互換と移行

- **保存キーと JSON の形は変えない**（追加だけ）。古いバックアップ・ドライブのデータはそのまま読める
- 追加するもの:
  - `Subscription.endMonth`（JSON に `endMonth: "YYYY-MM"`。無ければ「終了月なし」）
  - 家計の設定 `saved_reserve_amount`（自由に使える金額の確保額。書き出し・ドライブ同期に入る）— Q3
  - 端末ごとの設定（書き出し・同期に入れない `local_` 始まり）: `local_home_layout`（ホームの並び）、`local_forecast_baseline`（変化理由の比較基準）— Q2・Q4
  - `saved_schema_version`（保存形式の版。移行の順番を決める）
- 削除する機能のデータ: `saved_schedule_suggestions`・`saved_mail_entity_links`・`local_mail_schedule_*` は読み書きをやめる。
  古いバックアップに入っていても無視して読める。端末に残っている値をどうするか — Q5
- 移行の仕組み: `saved_schema_version` が古ければ、起動時に順番に移行（各移行は何度走らせても同じ結果）。
  今回の変更は追加だけなので、**古い版のアプリに戻しても読める**（古い版は知らないキーを無視。ただし古い版で保存すると `endMonth` は消える）
- 移行の前の安全策: 形式が変わる移行（今回は無い）の前には復旧点と同じ仕組みで全キーを控える
- 検証: 往復テスト（書き出し→取り込み→書き出しが一致）、古いバックアップの取り込みテスト、保存の途中停止の再生テストを Store に対して流す

## 9. 新機能の仕様案

### 9.1 予想残高の変化理由（依頼 6）
- 比較の単位: 同じ年月の月末の見込み（今月末・来月末・翌々月末）
- 記録するもの（端末ごと）: 月ごとに「起点・各行（種類・名前・日付・金額・識別キー）・月末」と、記録した日時
- 識別キー: カードの請求 `card:<カード>:<請求の月>`、給料 `salary:<勤務先>:<支払月>`、定期 `sub:<id>:<月>`、予定 `plan:<id>:<日付>`、
  ローン `loan:<id>:<月>`、頭金、PayPay、予定入金 など（確認待ちの ID と同じ考え方）
- 差分の作り方（n 月の場合）: 起点の差（残高の修正・反映）＋ 0〜n 月の各行の差を識別キーで突き合わせる。
  増減・新規・消えた・**月をまたいで移った**（引き落とし日の移動）を分類し、理由の名前でまとめる
  （例: カードの請求の増加は、増えた期間の明細の追加・削除・変更から「Amazonの利用 −¥2,500」と名前を付ける）
- **差分の合計は月末の差と必ず一致する**（月末＝起点＋行の合計なので、恒等式として成り立つ）。テストで固定する
- 月の替わり: 比較基準にその年月が無い（翌々月が新しく入った）ときは「前回の記録なし」と出す。今月が過ぎた月の行は
  「反映済みの入出金」として起点の差と一緒に出す（合計は一致したまま）
- 初回・データの復元: 比較基準が無い／取り込みでデータが置き換わったときは基準を取り直し「比較できる前回の記録がありません」
- **比較基準をいつ更新するか** — Q2（推奨: 本人が「確認した」を押したときだけ。同期や再描画では変わらない）

### 9.2 自由に使える金額（依頼 7）
- 式: `max(0, 期間中の最低予想残高 − 確保しておきたい金額)`。マイナスなら 0 と、別に「不足 ¥X」
- 期間: 今日から翌々月末まで。**今日の口座残高も候補に入れる**（今の `lowestBalance` は今日の残高から始めるので満たす）
- 計算は `ForecastEngine` の行（予想と同じ）。月末だけでなく途中の日も見る。財布は入れない。
  確認待ち（日付が過ぎて未処理）のうち予想に入っているものは引く（二重計上ゲートの規則のまま）
- 「見込み」の行（シフトからの給料など）があれば「予想に基づく目安です」と出す
- 根拠: 最低になる日・その日までの入出金・確保額。確保額は設定で変えられる（既定 0 円）— Q3

### 9.3 定期支払いの終了月（依頼 8）
- `endMonth`（最後の利用月、含む）。`isUsedIn(month)` を `start ≤ month ≤ end` にする（判定 1 か所のまま）
- カード払い: 終了月の利用分は翌月に落ちる（今の `isUsedIn(useMonth)` の規則のまま自然に満たす）
- 入力: 「終了月を指定しない」が既定。開始月より前は選べない（画面と Repository の両方で確かめる）
- 既存データは終了月なし。過去の履歴・銀行確定は消さない

### 9.4 操作の取り消し（依頼 9）
- 対象: シフトの削除、明細の削除（ゴミ箱へ）、予定支出・予定入金の削除、定期の削除、手入力データの削除・変更、確認待ちの処理（引く・スキップ）
- 方法: 操作ごとに「逆の操作」を定義した Command（例: 削除 → 同じ ID で戻す、引く → 入出金の履歴の取り消し、スキップ → 処理済みを外す）。
  画面下に「元に戻す」を約 8 秒出す。**取り消しも新しい変更として保存・同期する**（§15 A3）。取り消す前に、対象とそれに
  関係する記録がその後変わっていないかを確かめ、安全でなければ取り消さず理由を出す
- 外部への影響: カレンダーは「データから望ましい状態に合わせる」書き出しにするので、取り消しても予定は正しく戻る。
  ⚠️ 「同期の前に取り消せる」とは仮定しない（手動同期・復帰・他端末の変更がありうる）
- 対象外（実行前に確認を出す）: 取り込み・復元、ドライブの取り込み/上書き、Gmail の過去分の取り込み、Google 連携の解除、ゴミ箱を空にする
- 二重計上・復活の防止: 逆の操作も通常の取引として記録し、処理済みの ID・墓石（削除した明細を復活させない記録）を一緒に戻す

### 9.5 支出シミュレーション（依頼 10）
- 入力: 金額・利用日（既定は今日）・支払い方法（カード／口座から即時／現金＝財布）・カード・分割回数（カードで分割できる額のとき）
- 出力: 実際の引き落とし予定日（締め日・引落日・休日の規則）、今月末・来月末・翌々月末の前後、自由に使える金額の前後、最低残高、不足の有無
- 方法: 今のデータのスナップショットに仮の明細（または分割）を足したものを **同じ `ForecastEngine`** で計算する。
  Store には何も書かないので、保存・ドライブ・バックアップ・カレンダーは動かない（テストで固定する）
- 現金（財布）は口座の予想に影響しないことを表示する

### 9.6 ホームの並び替え（依頼 11）
- 項目: いまの残高／月末の見込み（＋変化）／自由に使える金額／確認待ち／次の引き落とし／お金の操作／今日の予定／収支の内訳／扶養の壁／目標貯金／固定費の見直し／年間サマリー
- 並び替え・表示/非表示・初期に戻す。設定の保存は端末ごと — Q4
- **警告の枠は並びの対象外**（常に一番上）: 保存の失敗・整っていない、同期の競合・再連携が必要、残高不足の見込み、要確認の請求
- 既定の並び（案）: 警告の枠 → いまの残高 → 月末の見込み（変化つき）→ 自由に使える金額 → 確認待ち → 次の引き落とし → お金の操作 → 今日の予定。
  収支の内訳・扶養の壁・目標・固定費・年間サマリーは既定で「詳しく見る」の下にたたむ

## 10. UI/UX の方針（詳細は `docs/design-system.md`）
- 今の雰囲気（ピンクの基調・やわらかい背景・丸いカード）を残し、トークン・テーマ・共通部品に集約する
- ホームは「いま・月末・使える額・やること」に絞り、詳細は開いて見る
- 色だけで区別しない（今の決まりを継続）。金額の表記は `yen()` 1 か所
- 片手操作: 主な操作は下半分。PC は最大幅と 2 列。読み込み中は前の値を出したまま印だけ出す（ちらつかない）

## 11. 開発の段階・完了条件・リスク

| Phase | 内容 | 完了条件 |
|---|---|---|
| 2 | テストと CI | 日付に依存するテストを時計固定に（B-1）。PR で test・analyze（info は失敗にしない）・Web ビルドを流す workflow（デプロイしない）。依存の向きのテストの枠 |
| 3 | メールから予定の機能を削除 | 関連コード・設定・画面・ホームの表示・テストを削除。古いバックアップの取り込みテスト |
| 4 | データ・Domain・保存・同期の整理 | 不変モデル・HouseholdData・HouseholdStore・Repository・Service 分割・ForecastEngine。**今の AppState は Store とエンジンへの委譲だけの薄い窓口にして画面はそのまま動かす**。差分テスト（旧 AppState と新エンジンを同じデータで比べる。架空データ＋乱数で作る大量のデータ）で一致 |
| 5 | 全機能の MVVM 化 | Riverpod 導入。画面ごとに ViewModel を作って移す。最後に AppState と provider パッケージを外す。各画面のウィジェットテスト |
| 6 | 自動更新・同期 | SyncCoordinator・同期状態・更新ボタンの整理・複数タブ。タイミング・バックオフ・競合のテスト（偽の時計とタイマー） |
| 7 | 新機能 | §9 の 6 つ。手計算テスト |
| 8 | デザインシステム・全画面 | トークン・テーマ・共通部品・全画面の見直し。撮影ハーネスで前後比較 |
| 9 | 性能・総合テスト | 予想の計算回数・保存量・起動時間を前後で比較。大量データ |
| 10 | 最終レビュー・文書 | CLAUDE.md・AGENTS.md・各文書の更新。GPT の実装レビュー用の案内 |

主なリスクと対策:
- **お金の計算の後退**（最大のリスク）: 手計算テスト・回帰の記録・差分テスト（旧と新を並べて比較）を各段階で流す
- **保存データの破壊**: キーと JSON の形を変えない。保存の途中停止・往復・古いバックアップのテストを Store に流し直す。実データでは試さない
- **一度に変えすぎる**: AppState を窓口として残しながら中身を移し、画面は Phase 5 で 1 つずつ移す。各段階でテスト・解析・ビルド・撮影
- **作業が長い**: 段階ごとにコミットし、`docs/migration-progress.md` を更新。作業ブランチへの push と下書き PR は許可済み（Q9）。main への push・マージ・公開はしない
- **Riverpod の導入**: 1 ライブラリだけ・コード生成なし。移行中は provider と併用し、最後に外す
- **複数タブ・ブラウザの違い**: Web Locks が無い環境でも、編集の権利（1 タブ）とリビジョンの確認で上書きを防ぐ（§15 S2）

## 12. 採用しなかった案

| 案 | 採用しない理由 |
|---|---|
| AppState を複数ファイル・extension に分けるだけ | 責任と依存が変わらない（依頼で禁止） |
| 機能ごとの Repository がそれぞれ保存する | 「全キーがそろって初めて有効」「取り込み中は全体を止める」が保てない |
| freezed・json_serializable（コード生成） | build_runner と生成物が増える。JSON の形を 1 文字も変えたくないので、手書きの `copyWith`・`fromJson`/`toJson` で十分 |
| go_router | 今はタブ＋画面の積み重ねで足りる。URL での遷移は今回の要件に無い（追加の提案 §14） |
| Bloc | 学習・記述量が多く、Riverpod で同じことができる |
| 最初から UseCase を全部作る | 公式どおり必要なところだけ（複数の Repository をまたぐ手順・複雑・再利用） |
| 差分を自動でマージするドライブ同期 | 家計データなので選ばせる（今の方針を継続） |
| connectivity_plus の追加 | Web はブラウザの `online` イベントで足りる。端末アプリは失敗時の再試行で代用 — Q8 |

## 13. 確認事項と回答（2026-12-18 確定）
回答: Q1 Riverpod 3（コード生成なし。flutter_riverpod 3.5.0 が Flutter 3.50 / Dart 3.14 で解決できることを確認）／Q2 「確認した」で更新、
初回と明示的なバックアップの復元で取り直す、通常のドライブ自動同期では消さない／Q3 確保額は全端末で共有／Q4 ホームの並びは端末ごと／
Q5 メールから予定のデータは消さず、読み書き・書き出しの対象外（登録済みの予定は残す）／Q6 推奨＋保存の排他（§15 S2）／
Q7 ホーム下部は既定でたたみ、設定で変えられる／Q8 connectivity_plus は足さない。通信状態と API の結果を分ける／
Q9 作業ブランチへの push と下書き PR を許可（main・マージ・公開・履歴の書き換えは禁止）／Q10 低リスクの Undo できる操作だけ確認を減らす
（金額の変更・確認待ちの引き落とし・一括削除・外部に影響する操作は確認を残す）／Q11 Gmail 5 分・ドライブ 2 分を基本に、測定で調整／
Q12 終了した定期は一覧に残す

以下は回答前の質問と推奨（記録として残す）:

| # | 質問 | 推奨 | 理由 |
|---|---|---|---|
| Q1 | 状態管理に Riverpod 3（コード生成なし）を採用してよいか | 採用する | §2。自動同期の解除漏れ防止・予想の共有・テストの差し替え。公式例の provider から外れる点は承知のうえ |
| Q2 | 変化理由の比較基準をいつ更新するか | 本人が「確認した」を押したときだけ（初回・復元時は自動で取り直す） | 同期・再描画・開き直しで差分が消えない。見る前に消えることが無い。代案: 毎日 0 時／前回アプリを閉じたとき |
| Q3 | 自由に使える金額の「確保額」を全端末で共有するか | 共有する（家計の設定として書き出し・ドライブ同期に入れる） | スマホと PC で別の額だと「使える額」が端末で違って混乱する |
| Q4 | ホームの並び・表示を全端末で共有するか | 端末ごと | スマホと PC で見たいものが違う。端末の画面幅に合わせた並びにできる |
| Q5 | 削除する「メールから予定」の、端末に残っている提案・対応関係のデータ | 今回は消さずに残し、読み書きだけやめる（書き出しにも入れない） | 誤って消すと戻せない。容量は小さい。不要と確認できた後の版で片付ける |
| Q6 | 複数のタブで開いたとき | 他のタブが保存したら、未保存の変更が無ければ自動で読み直す。あれば編集を止めて読み直しを促す。同期は 1 タブだけ | 古い内容での上書き（調査 B-5）を防ぐ |
| Q7 | ホーム下部（扶養の壁・目標・固定費の見直し・年間サマリー・収支の内訳）を既定でたたむか | たたむ（「詳しく見る」で開く。並び替えで出しておける） | 新機能（使える額・変化理由）を足してもホームを長くしない |
| Q8 | 通信の復旧の検知に connectivity_plus を足すか | 足さない | Web はブラウザの `online` イベントで足りる。端末アプリは失敗時の再試行で代用 |
| Q9 | 作業ブランチへの push と下書き PR | 段階の区切りごとに作業ブランチへ push し、下書き PR で CI を回したい（main へのマージ・公開はしない） | 作業が数日に及ぶので、手元だけだとセッションが切れたときに失う恐れがある。CI の結果も見られる |
| Q10 | 元に戻せる操作の確認ダイアログを減らすか | 減らす（削除は確認なしで実行し「元に戻す」を出す）。元に戻せない操作は確認を残す | 不要な確認操作を減らす（依頼 12）。誤操作は Undo で守る |
| Q11 | 自動確認の間隔 | Gmail 5 分・ドライブ 2 分（ドライブは付加情報だけで判定）。非表示中は止める | §6.1 の見積もりで API 制限・通信量とも十分小さい |
| Q12 | 定期の終了月を過ぎた定期の扱い | 一覧に「終了」と出して残す（消さない） | 過去の支出・年間支出の根拠として残す |

## 14. 追加で改善をおすすめする箇所
- Gmail の差分取得（history API）で通信をさらに減らす
- go_router で URL を持たせ、ブラウザの戻る・再読み込みで画面を保つ
- ローカルの診断ログ（同期の失敗・保存の失敗を端末内に残して「同期の状態」で見られる）
- 定期的なバックアップの催促（ドライブ未連携の人向け）
- lint を強める（`DateTime.now` を lib/ui・lib/domain で禁止する独自の検査をテストで）

## 15. 設計レビュー（GPT・第 1 回、2026-12-18）の指摘と採否

指摘はそのまま採用せず、今のコードと公式資料で確かめてから決めた。

### S1. 差分保存の安全性 — **採用（差分保存は今回やらない）**
- 検証: 今の保存は一時保存に**全キー**を入れる（`app_state.dart` の `_writeValues`・`_enqueueWrite`）。前の保存が途中で失敗して一時保存が
  残っていても、次の保存の一時保存も全キーなので、上書きしても失う情報が無い。差分方式にすると、前回の一時保存（キー A・B）が残った状態で
  次の保存（キー C だけ）が一時保存を上書きし、B が書かれないまま記録から消える。指摘のとおり
- 決定: MVVM 移行中は全量保存（今の方式）をそのまま Store に移す。差分保存は Phase 9 の測定のあと、独立した工程で検討する。
  採用するなら「未完了の全変更を合わせて保持」「削除したキーの復元」「途中終了・連続失敗・復旧失敗」を全量と同等以上とテストで示す

### S2. 複数タブの書き込み競合 — **採用（保存そのものを排他する）**
- 検証: 今は各タブがメモリに全データを持ち、保存は自分のメモリの全キーを書く。`storage` イベントの監視も無い（調査 B-5）。
  キーは 1 つずつ書くので（`_writeValues` のループ）、他のタブの `storage` イベントは**保存の途中**にも届く
- 決定（3 重の守り）:
  1. **編集の権利は 1 タブだけ**: 表示中（前面）のタブが権利を取る（`local_editor_lease` にタブ ID と期限。前面にいる間 5 秒ごとに延長）。
     権利の無いタブは読み取り専用（「別のタブで開いています。このタブで編集する」）。押すと最新を読み直してから権利を取る
  2. **保存の直前にリビジョンを確かめる**: 保存のたびに `saved_store_revision`（増える番号＋書いたタブ ID）を**全キーの後・一時保存を消す前**に書く。
     保存を始める前に永続化済みのリビジョンが「自分が読んだもの」と違えば保存せず、上書きしない（取り込みと同じく、編集を止めて読み直しを促す）
  3. **途中状態を読まない**: 他のタブは `saved_store_revision` の `storage` イベントだけを見て読み直す（全キーが書き終わった後に書かれる印）。
     読み直しは一時保存が残っていれば起動時と同じ回復の手順を通す
  - 排他: Web Locks（`navigator.locks`、`pocket-maid-store`）があれば、権利の取得・リビジョンの確認・保存を同じ鍵の中で行う。
    無い環境（古いブラウザ）では 1 と 2 だけで守る（権利と確認の間に他のタブが書く隙は数ミリ秒。その場合も 2 で上書きを断る）
  - 同期（Gmail・ドライブ・カレンダー）も編集の権利を持つタブだけが行う
  - テスト: 2 つの Store が同じ保存先（偽の localStorage と偽の storage イベント）を共有する形で、同時保存・古い状態からの保存・途中のイベントを再現する

### S3. Google ドライブの端末間同時更新 — **採用（検出して復旧できる形にする）**
- 検証: 今は「判定（check）→ 書き込み（write）」の間に他の端末が書くと、後から書いた方が黙って勝つ（`drive_sync.dart` の `pushNow`）。
  判定は更新時刻（`updatedAt`）だけに頼っている
  また、ファイルが無いとき 2 台が同時に作ると、`appDataFolder` に同じ名前のファイルが 2 つでき、`_findFileId` は先頭の 1 つだけを見る
- 公式資料の確認（2026-12-18、developers.google.com の Drive API v3 リファレンスとガイド）:
  - `files.update`（PATCH）の問い合わせパラメータは addParents・keepRevisionForever・ocrLanguage・removeParents・supportsAllDrives・
    uploadType・useContentAsIndexableText・includePermissionsForView・includeLabels だけで、**条件付き更新（If-Match・前提の版）は無い**。
    ETag への言及はパフォーマンスのガイドの一般論 1 行（「API が ETag を使うなら…」）だけ。⚠️ 文書に無い If-Match には頼らない
    （使っている googleapis 14.0.0 の `files.update` にも前提の引数は無い）
  - `File` には `version`（サーバーでの変更ごとに増える番号）・`headRevisionId`・`md5Checksum`・`appProperties` がある
  - 版（revisions）: 中身がファイル（blob）の場合、最新でない版は**通常 30 日保持**。ただし「残す（keepForever）」でない版が 100 個あって
    新しい版を上げると、それより早く消えることがある。最新の版は消えない。`keepForever` は 1 ファイル 200 個まで（容量に数える）。
    `revisions.get` に `alt=media` で過去の版の中身を取れる。`revisions.list` は既定で id・mimeType・kind・modifiedTime だけ返す（`fields` で `md5Checksum` も取れる）
- 決定（時刻と端末名には頼らず、**版の ID の系譜**で判定する。時刻・端末名は表示だけに使う）:
  1. **中身を落とす前にメタデータで判定**: `files.get(fields: id,version,headRevisionId,md5Checksum,modifiedTime,appProperties)`。
     `headRevisionId` が前回そろえた版（`driveBaseRevision`）と同じなら中身は落とさない（調査 B-4 の毎回全体を落とす問題も解消）
  2. **書き込みに系譜を載せる**: 書くときに同じ PATCH で `appProperties` に `baseRev`（この書き込みの元にした版）・`writerId`（端末ごとの乱数。
     `local_` 始まりで書き出し・同期しない。個人情報ではない）・`schemaVersion`・`updatedAt`・`contentHash`（data の SHA-256）を載せる
  3. **書く直前にもう一度メタデータを見る**: `headRevisionId` が `driveBaseRevision` と違えば書かず、判定（取り込む／競合）に戻る
  4. **書いた後に検証する**: 応答の `headRevisionId`（自分の版）を受け取り、`revisions.list(fields: revisions(id,md5Checksum,modifiedTime))` で
     自分の版の**直前の版**が `driveBaseRevision` かを確かめる。間に別の版があれば「別の端末の変更を上書きした可能性」として競合にし、
     その版を `keepForever` にして消えないようにする（解決したら戻す）。検証できなかったら（通信の失敗など）「検証待ち」を保存し、次の回にやり直す。
     「最新」とは出さない（一部成功を全部成功に見せない）
  5. **相手の端末でも検出する**: 次の判定で最新の版の `baseRev` が自分の知っている版（`driveBaseRevision`）と違えば、
     最新を書いた端末は自分の版を見ていない（上書きされた）ので、黙って取り込まず競合として選ばせる。
     2 台のどちらかの検出が失敗しても、もう一方で気づける
  6. **2 つのファイル**: 作る直前に一覧し直す。それでも 2 つ以上あれば、作成時刻が最も古いものを正本にする（どの端末でも同じ結論になる）。
     ほかの中身が違えば競合として選ばせる。**自動では消さない**
  7. **古い版のアプリが書いた版**（`baseRev` が無い）: 系譜が分からないので、この端末に未同期の変更があれば競合、無ければ A7 の確認を経て取り込む
  8. **この端末が変わったかを、時刻ではなく中身で決める**（2026-12-23 追記。GPT 再レビュー R1 の提案への答え）: 最後に同期したときの中身の
     ハッシュ（`contentHash` と同じ計算）を同期の記録に持ち、今の中身のハッシュと違えば「この端末に未同期の変更あり」とする。
     手動の復元・時計のずれ・時刻だけの更新のどれでも判定が変わらない。計算は保存のたびではなく、判定するときだけ（全データの書き出しが要る）。
     変更時刻は表示と、ハッシュがまだ無い端末（更新した直後）の判定にだけ使う
  9. **入力の画面・確認の画面を開いている間は、自動の取り込みを待たせる**（同 R2）: 取引の中の確認で古い額の反映は防げるが、
     打っている途中の残高が下で入れ替わるのは防げないため
  - 競合の選択肢: 「この端末の内容を残す」「ドライブ（相手）の版を取り込む」。相手の版は `revisions.get(alt=media)` で取り、件数と日付の範囲を見せてから選ぶ。
    どちらを選んでも、選ばなかった版は解決まで `keepForever` で残す。今までどおりマージはしない
- 残るリスクと復旧:
  - 書く直前の確認と書き込みの間（数百ミリ秒）に他の端末が書くことは防げない。上の 4・5 で**後から**検出し、版から戻せる
  - 両方の端末で検出に失敗し、さらに 30 日以内（または 100 版以内）にどちらも開かなければ、上書きされた版が消えることがある。
    検出に失敗したら次回やり直す（4）ので、実際には両方の端末が長期間開かれない場合に限られる
  - `revisions.list` が使えない（権限・API の失敗）ときは検証できなかったと表示し、診断ログに残す。自動保存は続けるが「最新」とは出さない
  - テスト: 偽のドライブ（版の ID・`baseRev`・版の一覧・消える版を持つ）で、同時書き込み・検証の失敗と再試行・2 つのファイル・古い版の書き込み・
    版が消えていた場合を再現する（`docs/testing-strategy.md`）

### A1. HouseholdStore の肥大化 — **採用**
Store は**正本と書き込みの入口（`transact`）を 1 つに保つ窓口**だけにし、中身を部品に分ける:
`HouseholdState`（正本。中のモデルは不変）とリビジョン・`PersistenceEngine`（全量の一時保存・本体・直列化・false の扱い）・
`StartupRecovery`（起動時の回復）・`ImportGate`（取り込みの鍵と世代）・`TabCoordinator`（編集の権利・リビジョンの確認・storage イベント）・
`UndoJournal`（取り消しの記録）・`repairHousehold`（自己修復。純粋関数）。各部品は単体でテストする。Store の行数の目安は 300 行以内

### A2. Domain と UseCase の依存の向き — **採用**
UseCase が data の Repository を使うと「domain は domain 以外を見ない」と矛盾する。Repository の**抽象**を `lib/domain/repositories/` に置き、
実装を `lib/data/repositories/` に置く（公式の「抽象の Repository クラスを使う（強く推奨）」とも合う）。
依存: domain → domain だけ／data → domain・services／ui → domain（と組み立ての `lib/app/` から data）。
`lib/app/providers.dart` だけが実装を結線する。`test/architecture_test.dart` で固定する

### A3. Undo の同期安全性 — **採用**
- 取り消しは**新しい変更として**保存・ドライブ同期する（「同期の前なら消せる」とは仮定しない）
- 取り消せるか（前提）を取り消す時点で確かめる: 対象の内容が取り消し時の記録と同じ／取り込みで中身が置き換わっていない（世代）／
  関係する記録（削除した明細の墓石・処理済みの ID・払い済み・入出金の履歴・カレンダーの予定 ID）が想定どおり。違えば取り消さず理由を出す
- カレンダー: 削除で予定がもう消えていたら、戻すシフト・予定の `calendarEventId` を外して戻し、次の書き出しで作り直す（二重にしない）
- 対象（Q10）: 低リスクで逆操作が安全なもの（シフト・明細・予定支出/入金・定期の削除、手入力の変更）だけ確認を減らす。
  金額の変更・確認待ちの引き落とし・複数の一括削除・外部に影響する操作は確認を残す（Undo もできるものは出す）

### A4. 変化理由 — **採用**
- 識別: カードの請求 `card:<カード>:<請求の月>`。明細は Gmail 由来なら `sourceId`（メール ID＋行。取り込み直しでも変わらない。
  明細の `id` は取り込み直しで作り直されるので使わない）、手入力は `id`
- 内部の切り替えと実際の変化を分ける: 利用明細の見込み → 銀行確定に変わっても**金額が同じなら理由を出さない**（「確定に変わった」は金額 0 の補足）。
  名前の変更・カードの別名でのまとめは識別を名前で結び直してから比べる（同じ金額なら理由を出さない）
- 明細単位の理由は、請求額の差が明細の追加・削除・変更の合計と**一致するときだけ**出す。一致しなければ「カード請求額の変更」とだけ出す（推測しない）
- 比較基準は通常のドライブ自動同期では消さない。他の端末の変更による差も理由として出す（Q2）

### A5. 自由に使える金額 — **採用**
- 同じ日の順番: 銀行の処理順は分からないので、**同じ日は出金を先、入金を後**として最低残高を求める（慎重な側）。
  今の `lowestBalance`（2026-12-18 時点の `lib/finance/forecast.dart:90`。Phase 4-2 で `lib/domain/forecast/forecast.dart` へ移した）は同じ日をまとめて足してから比べる（給料で引き落としが相殺される）ので変える。
  最低残高・不足日・不足の通知もこの規則にそろえる（仕様変更。手計算テストを足し、前後を記録する）
- 安心できない状態では大きな数字として出さない: 請求の月が判定できない銀行確定（要確認）がある、残高が古い（14 日以上）、
  保存が整っていない、ドライブが競合中、のときは「参考」と理由を出し、金額を目立たせない
- 慎重な予測: 「見込みの入金（シフトからの給料など未確定）を除くと ¥X」を根拠のシートに併記する（同じエンジンで入金の確からしさで絞るだけ）

### A6. Riverpod のライフサイクル — **採用（テストを足す）**
`docs/testing-strategy.md` に追加: Provider の作り直しと破棄、非同期の完了後の古い結果を捨てる、タイマー・リスナーの重複防止、
同期の多重起動防止、復帰を繰り返したとき。⚠️ Riverpod 3 は失敗した Provider を**自動で再試行する**ので、`ProviderScope(retry: ...)` で
無効にし、再試行は自前のバックオフ 1 つに寄せる（重複させない）。予想の Provider が不要に計算し直さないことを回数で確かめる

### A7. 旧バージョンとの混在 — **採用**
- 書き込んだ版を記録する: 保存のたびに `saved_writer_schema`（保存形式の版）を書く。ドライブのファイルには `appProperties.schemaVersion`
- 新しい情報の控え: 新しい形式だけが持つ情報（定期の終了月など）を `local_schema_ext`（端末だけ）にも控える
- 検出と保護: 端末の保存を古い版（`saved_writer_schema` が古い・無い）が書いていたら、控えと比べて失われた情報を一覧にし、戻すか選ばせる。
  ドライブから古い版のデータを取り込むときは、確認なしに取り込まない（「古い版で保存されたデータです。終了月などが失われている可能性があります」）。
  その状態ではドライブへの自動保存も止め、選ばせる
- 古いタブ: Service Worker の更新で新しいビルドに切り替わる（`web/index.html`）。切り替わる前に古いタブが保存しても上の検出で分かる
- 残るリスク: 古い版の端末アプリ（iOS）がドライブに保存し、新しい版の端末がその前に取り込まずに上書きした場合は、競合として選ばせる（S3）

### A8. 自動同期と編集中の入力 — **採用**
- 編集中の印: フォーム・ダイアログ・シートを開いている間は `EditingSession` を持つ（ViewModel が開始・終了）。
  ドライブの**自動の**取り込みは編集中は待つ（保存は続ける）。手動の取り込みは「編集中の内容があります」と確かめる
- 古い入力で上書きしない: 編集はもとの内容（読んだときの版）を持ち、保存時に対象が変わっていれば上書きせず「ほかで変更されました」と選ばせる
  （Repository の更新は対象ごとに版を確かめる）

### Q8 の補足 — 通信状態と API の結果を分ける
ブラウザの `navigator.onLine`・`online`/`offline` イベントは「端末がネットにつながっていそうか」だけ。表示は「オフライン（端末）」と、
各チャネル（Gmail・ドライブ）の**実際の API の結果**（成功・失敗の種類・時刻）を別に持つ。オンラインでも API が失敗すれば失敗と出す

### 追加改善の採否（ユーザーの決定）
- 採用: 端末内の診断ログ（個人情報を入れない。金額・カード名・メール・名前は記録しない。種類・時刻・件数・結果だけ。最大 300 件・30 日）、
  アーキテクチャを守る自動検査の強化（`DateTime.now()` の禁止範囲・依存の向き・保存キーの書き込み口）、ドライブ未連携の人への控えめなバックアップの案内
- 見送り: go_router への移行、Gmail History API への全面移行
