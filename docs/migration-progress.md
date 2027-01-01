# 全面刷新の進捗（再開用）

会話・セッションが切れても続きから再開できるように、段階・完了・未完了・判断・検証結果・次の作業を書く。
再開するときは: この文書 → `git status`・`git log` → `docs/architecture-plan.md` の該当章 の順に見る。

## 基本情報
- 依頼: 2026-12-18「全面アーキテクチャ刷新・UI/UX改善・機能拡張」（Phase 0〜10）
- 開始時の main: `58d564a`（公開中の版と同じ）
- 作業ブランチ: `claude/zen-heisenberg-xq1194`。下書き PR: https://github.com/Subaru20060401/future-app/pull/4
  - push と下書き PR は許可済み（Q9）。段階の区切りで push し CI を確認する。**main への push・マージ・本番公開・公開履歴の書き換えは禁止**
  - **2026-12-23 に方針が変わった**: GPT の中間レビューでは止まらない。Phase 10 の完了まで自律的に進め、GPT の独立レビューは最後に 1 回。
    止まるのは、完了・週間の使用量が 80%・本人にしか決められないこと・安全に続けられない問題のときだけ。再開の手順は `docs/resume.md`
- Flutter 3.50.0 / Dart 3.14.0（`/opt/flutter-sdk/flutter/bin`）。2026-12-20 にコンテナが入れ替わってからは CI と同じ 3.50.3 / Dart 3.14.3
  （入れ替わると Flutter・未 push の作業が消える。⚠️ 区切りごとに push する）
- ⚠️ `flutter pub get` で `pubspec.lock` と `windows/flutter/generated_*` が書き換わる。ツールの再生成なのでコミットしない（`git checkout --` で戻す）

## 段階
| Phase | 状態 | メモ |
|---|---|---|
| 0 現状調査・変更前の記録 | **済み**（2026-12-18） | `docs/architecture-survey.md`・`docs/screenshots/before/` |
| 1 設計・状態管理の選定・移行計画 | **済み**（GPT レビュー第 1 回を反映） | `docs/architecture-plan.md`・`design-system.md`・`testing-strategy.md`・`review-handoff.md` |
| 2 テストと CI | **済み**（2026-12-18） | 時計の固定・画面の今日・PR の CI・依存の向きと自動検査 |
| 3 メールから予定の削除 | **済み**（2026-12-18） | データは残し、読み書き・書き出しの対象外（Q5） |
| 4 データ・Domain・保存・同期の整理 | **済み**（4-1〜4-8。4-7 は 2026-12-23 に判断を変えて不変にした） | 下の「Phase 4 の進め方」 |
| 5 全機能の MVVM 化 | **済み**（2026-12-23。5-1〜5-8） | 下の「Phase 5 の進め方」。第 2 回レビューと再レビューの指摘（R1〜R5）は修正済み |
| 6 自動更新・同期 | **済み**（2026-12-23。独立レビューの指摘も修正） | 順番は `docs/phase6-risks.md` §5。下の「Phase 6 の記録」 |
| 7 新機能 | **済み**（2026-12-24。独立レビューの指摘 6 件も修正） | 下の「勤務先の退職済み」「Phase 7 の記録」 |
| 8 デザインシステム・全画面 | **済み**（2026-12-24） | `docs/design-system.md`・下の「Phase 8 の記録」 |
| 9 性能・総合テスト | **済み**（2026-12-24） | 下の「Phase 9 の記録」 |
| 10 最終レビュー・文書 | 済み | 下の「Phase 10 の記録」。このあと GPT の独立レビュー |

## 変更前の検証（Phase 0）
- `flutter test`: 786 成功・2 スキップ・1 失敗（`payday_calendar_test.dart:142`、日付依存。Phase 2 で直した）（2026-12-18 訂正: 記録した実行ログ `+786 ~2 -1` のとおり成功は 786）
- `flutter analyze lib/`: 52 件（info のみ）／`flutter analyze`: 86 件（test の warning 2・info 9 を含む）
- Web ビルド: 成功・48 秒・`main.dart.js` 6.33MB（gzip 1.61MB）
- 性能の数値: `docs/architecture-survey.md` §1（計測のテストは `docs/perf/perf_probe_test.dart.txt` に保存。Phase 9 で同じ方法で比べる）

## 判明した不具合（Phase 0）
- B-1 テストが実際の日付で落ちる（時計を固定しないテスト 36 ファイル）→ Phase 2
- B-2 チップの文字が出ない（テーマのフォント指定漏れ）→ Phase 8（小さいので Phase 2 の後に先に直すかはユーザーと相談）
- B-3 自動保存が画面の通知でも動く → Phase 6
- B-4 ドライブの確認で毎回全データを落とす → Phase 6
- B-5 複数タブで古い内容で上書きしうる → Phase 6

## 決まったこと（2026-12-18）
ユーザーの回答（Q1〜Q12）は `docs/architecture-plan.md` §13、設計レビューの指摘の採否と理由は §15。要点:
- 状態管理: **Riverpod 3（コード生成なし）**。flutter_riverpod 3.5.0（2026-11-06 公開の安定版）がこの SDK で解決できることを確かめた。
  ⚠️ 自動再試行は `ProviderScope(retry:)` で無効にし、自前のバックオフ 1 つにする
- 変化理由の比較基準: 「確認した」で更新。初回・明示的な復元で取り直す。ドライブの自動同期では消さない
- 確保額: 家計の設定（全端末で共有）。ホームの並び・表示・下部の折りたたみ: 端末ごと（下部は既定で折りたたみ）
- メールから予定: データは消さず、読み書き・書き出しの対象外。登録済みの予定は残す
- connectivity_plus は入れない。端末の通信状態と API の結果を分けて持つ
- Undo: 低リスクの操作だけ確認を減らす。金額・確認待ち・一括削除・外部に影響する操作は確認を残す
- 間隔: Gmail 5 分・ドライブ 2 分を基本に、実測で調整
- 終了した定期: 消さずに「終了」として一覧に残す
- 指摘の採否（すべて採用。理由と検証は §15）:
  - S1 差分保存は今回しない（今の一時保存は全キーなので途中失敗でも失わない。差分にすると失う）
  - S2 複数タブ: 編集の権利 1 タブ・保存直前のリビジョン確認・全キーの後に書く印だけで読み直す（Web Locks があれば同じ鍵の中で）
  - S3 ドライブ: 公式資料で条件付き更新が無いことを確認。版の ID の系譜（`baseRev`）と、書く直前の確認・書いた後の版の一覧で検出し、版から戻す
  - A1 Store を部品に分ける／A2 Repository の抽象は domain／A3 Undo は新しい変更として同期／A4 変化理由は安定した識別と一致するときだけ明細単位
  - A5 同じ日は出金を先に（最低残高・不足日・通知も。仕様変更）／A6 Riverpod のライフサイクルのテスト／A7 書いた版を記録して古い版の混在を検出
  - A8 編集中はドライブの自動の取り込みを待つ
  - 追加: 端末内の診断ログ（個人情報なし・300 件・30 日）、自動検査の強化、ドライブ未連携の人へのバックアップ案内。見送り: go_router・Gmail History API
- テスト: `docs/testing-strategy.md` §6

## Phase 2 の記録（2026-12-18）
- 時計: 時計を渡さずに `AppState` を作っていたテスト 37 ファイルを固定の時計にした（既定は `test/support/test_app.dart` の
  `kTestNow`＝2026-12-18 10:00。`payday_calendar_test` はテストが決めていた 2026-10-15）。テスト側の `DateTime.now()` も同じ時刻にそろえた
- 画面の「今日」: 画面・部品 14 ファイルの `DateTime.now()` を `AppState.clockNow()` に替えた（支払いの絞り込みの初期月・カレンダーの初期日・
  内訳・予算・収入・追加のダイアログの初期日など）。Gmail の取得期間（先月 1 日から）も AppState の時計にした（`gmail_sync.dart`）
  - 💡 動作は変わらない（本番の時計は実際の時刻）。変わるのはテストで時刻を固定できること
  - 残り（ID の採番・認証/トークンの期限・ロック・ファイル名・廃止予定のメールから予定）は `architecture_test` の表で固定
- CI: `.github/workflows/pr-check.yml`（PR で test・`analyze --no-fatal-infos lib/`・Web ビルド。デプロイしない）
- 自動検査（`test/architecture_test.dart` に 12 件）: 新しい層の依存の向き（domain・data/services・data/repositories・data・ui・View）、
  domain の `DateTime.now()` 禁止、`lib` の `DateTime.now()` の表、テストの時計、家計のキーの書き込み口
  - ⚠️ 検査で見つかった既知の例外: 読込の途中で家計のキーを保存の列を通さずに直接書く箇所が 2 つ（`saved_salary_paid_through` の
    一度きりの移行、`saved_card_payment_days` の初回の既定カード）。保存の列に寄せると起動のたびに全量の保存が走り、回復待ちなど起動時の
    テスト 6 件の前提が変わったため、Phase 4（Store の起動時の移行）で直す。表に名前と理由を書いて固定した
- テストの警告: `storage_recovery_test.dart` の使っていない import を消した（`gmail_schedule_fetch_test.dart` の警告は Phase 3 でファイルごと消える）
- 検証: `flutter test` 801 成功・49 スキップ（撮影 47・メールから予定 2）・失敗 0。UTC と `TZ=Asia/Tokyo` の両方。
  `flutter analyze --no-fatal-infos lib/` は警告 0（info 52 は変更前と同じ）。Web ビルド成功（44 秒）
- 試してだめだったこと: `faketime` で日付をずらして全テストを流す（`flutter_tester` が止まる・Dart VM が異常終了）。`docs/testing-strategy.md` §4.1

## Phase 3 の記録（2026-12-18）
- 消したもの（コード）: `lib/mail_schedule_rules.dart`・`mail_schedule_service.dart`・`mail_schedule_models.dart`・
  `screens/mail_schedule_screen.dart`・`widgets/mail_schedule_review_sheet.dart`、Gmail の予定用の取得（`fetchScheduleMails` ほか）、
  AppState の提案・対応関係（フィールド・承認/保留/却下・ホームの確認待ち・書き出し/取り込み/保存/読込・自己修復の片付け）、
  設定の「メールから予定（試験中）」の節、ホームの通知の種類、評価用の `tools/evaluate_mail_schedule.dart`・`render_mail_schedule_report.py`
- 残したもの: 端末の保存キー 4 つ（`AppState.kRetiredKeys`）は**読まない・書かない・書き出さない・消さない**。登録済みの予定・シフトは残る
  （提案への参照を持たない）。当時の文書は `docs/archive/mail-schedule/` へ移した
- テスト: 機能を消したので、その機能のテスト 9 ファイル（成功 120 件・スキップ 2 件）を消した
  （`mail_schedule_*` 7 ファイル、`gmail_schedule_fetch_test`、見本の提案の片付けの `sample_suggestion_cleanup_test`）。
  代わりに `test/retired_mail_schedule_test.dart`（6 件）で、古いキーを書かない・消さない・値が残る、書き出しに含めない、
  以前の版のバックアップ（提案入り）を取り込める、登録済みの予定が残る、ホームに出ない、を確かめる。
  保存の列に古いキーを戻すと 2 件落ちることも確かめた
- 撮影のハーネスから、消した画面を外した
- 検証: `flutter test` 687 成功・46 スキップ（撮影 46）・失敗 0。`flutter analyze`（全体）は警告・エラー 0（info 84）、`lib/` は info 50。
  Web ビルド成功。`main.dart.js` 6,329,912 → 6,237,582 バイト（gzip 1,612,335 → 1,584,498）
- ⚠️ 残るリスク: 古い版のアプリ（更新前のタブ・iOS アプリ）が新しい版の書き出し（提案の記録なし）をドライブから取り込むと、
  その端末では提案の記録が空で保存される（古い版の動作）。新しい版の端末のデータは消えない。旧版の混在の検出は Phase 6（設計 §15 A7）

## Phase 4 の進め方（2026-12-18 に決めた小さな段階。各段階でテスト・解析・ビルドを通してコミット・push・CI）
画面はそのまま動かし、AppState の中身を外へ移して、最後に AppState を委譲だけの窓口にする（設計 §11）。
| 段階 | 内容 | 状態 |
|---|---|---|
| 4-1 | 差分テストの記録: 乱数（種を固定）で作る架空の家計データを多数作り、**今の AppState の出力**（予想の行・最低残高・不足日・確認待ち・支出の内訳・カレンダーの引き落とし・年間集計など）を記録する。以後の段階は毎回これと一致させる | **済み**（`test/regression/parity_test.dart`。120 件・記録は 3ddf624 の出力） |
| 4-2 | Domain の置き場所（移動だけ）: `lib/models`→`lib/domain/models`、`finance/billing_dates`・`japanese_holidays`→`lib/domain/rules`、`finance/forecast`→`lib/domain/forecast`。ID の採番を時刻に依らない `lib/domain/ids.dart` へ。依存の検査を domain に向ける | **済み** |
| 4-3 | `HouseholdData`（家計データの読み取り専用の見え方）と計算の移動: 予想・確認待ち・支出・給料・請求の計算を `lib/domain` の純粋な関数へ移し、AppState はそれを呼ぶだけにする | **済み** |
| 4-4 | `HouseholdStore`（`lib/data/stores`）: 保存の列・一時保存・復旧点・起動時の回復・取り込みの鍵と世代・自己修復を移す（全量保存のまま。§15 S1）。読込の途中の直接書き込み 2 つ（Phase 2 の既知の例外）もここで保存の列に寄せる | **済み** |
| 4-5 | Service の分割（`lib/data/services`）: 端末の保存（false も失敗）、Google の認証・Gmail・ドライブ・カレンダーの API。メールの解析は純粋な関数として `lib/domain/gmail` へ | **済み** |
| 4-6 | Repository: 抽象を `lib/domain/repositories`、実装を `lib/data/repositories`（Store の取引を使う）。AppState の変更系のメソッドはそれを呼ぶだけにする。下の 4-6a〜4-6f に分けて進める | **済み** |
| 4-6a | 家計データの正本を Store へ: 全項目を `HouseholdState`（domain）に、保存・読込・書き出し・取り込みの形を `HouseholdCodec` に。Store が正本・`revision`・`transact` を持つ。AppState の項目は同じ名前の転送にする | **済み** |
| 4-6b | Repository の枠（抽象・実装・結線・依存の検査）と、シフト・勤務先・予定・やること | **済み** |
| 4-6c | カード・明細（ゴミ箱・墓石・メモ・Amazon の付け替え・別名・請求の月・引落日・締め日・アイコン・金利） | **済み** |
| 4-6d | 分割・定期・ローン・予定支出 | **済み** |
| 4-6e | 残高・入出金・確認待ち（`applyDraw`・`skipDraw` の二重に引かない判定）・予定支出の「払った」と取り消し・給料・予定入金・PayPay・予算・目標 | **済み** |
| 4-6f | Gmail の作り直し（`reconcilePayments`）の照合を `domain/gmail` へ、反映をカードの Repository へ。シフトの CSV 取り込み。カレンダーの記録 | **済み** |
| 4-7 | 不変のモデル: フィールドを final にして `copyWith`。Store の取引でスナップショットを置き換え、変わったときだけリビジョンを上げる | **判断済み: 不採用**（下の 4-7 の記録。代わりの守りを足した） |
| 4-8 | 仕上げ: AppState が委譲だけになっていることを確かめる（行数・責務）。文書の更新 | **済み**（下の 4-8 の記録） |

### 4-1 の記録（2026-12-18）
- `test/support/random_household.dart`: 種から架空の家計データを作る（カード・明細・請求予定・銀行確定（ずれ・判定できない日を含む）・分割・ローン・
  定期・予定の入出金・PayPay・ATM・勤務先・シフト・実給料、確認待ちの一部を処理）。「今」は月末・年末年始・2 月末・うるう年などから選ぶ
- `test/support/snapshot.dart`: 回帰の記録の項目（`snapshotOf`。forecast_regression_test から移しただけ）＋予想の行・確認待ち・ホームの通知・
  請求の月・反映の推定・カレンダーの引き落とし・入出金の履歴・状態・扶養の壁（`paritySnapshotOf`）
- `test/regression/parity_test.dart`: 120 件 × 22 項目のハッシュを `parity_hashes.json` に記録（3ddf624 の出力）。約 33 秒
  - 偏りの確認: 確認待ちあり 118・不足日あり 101・給料の確認待ち 81・要確認の行 77・予定入金 44・振替 20（120 件中）
  - 2 回目・`TZ=Asia/Tokyo` でも一致。年末年始の休業日から 1/3 を外すと種 35・44 などで食い違いを検出することを確かめた

### 4-2 の記録（2026-12-18）
- `lib/models/*`→`lib/domain/models/`、`lib/japanese_holidays.dart`・`lib/finance/billing_dates.dart`→`lib/domain/rules/`、
  `lib/finance/forecast.dart`→`lib/domain/forecast/`（中身は変えずに移しただけ。`app_state.dart` からの再 export は残す）
- ID の採番: モデルの `DateTime.now()`（シフトの既定 ID・古い予定の ID）を `lib/domain/ids.dart`（起動ごとの 48 ビットの乱数＋連番）に替えた。
  形は「接頭辞-数字-連番」のまま。ID の中身を読むコードが無いことを確かめた
- 依存の検査: `lib/finance`・`lib/models` の検査を外し、`lib/domain`（dart:* と domain だけ・`DateTime.now()` 禁止）で見る
- 検証: 688 成功（差分テスト一致）・解析の警告 0・Web ビルド成功

### 4-3 の記録（2026-12-18）
- 準備（00d916a）: 差分テストに x で始まる 5 項目（支出・収入・予想の材料・カード・確認待ちの窓口。色・設定から計算したぶん・予算・
  勤務先ごとの収入・給料日・請求の候補・目標貯金など）を足し、18cf725 の出力で記録した。既存の 22 項目のハッシュは 120 件すべて同じ
- 作ったもの（`lib/domain`）:
  - `household/household_data.dart`: 家計データの読み取り専用の見え方（コレクションは Unmodifiable*View）と、項目を名前で読む `HouseholdView`
  - `household/household_calc.dart`: `HouseholdCalc(data, now)` が計算のクラスを組み立てる（必要になったときに 1 回だけ作る）
  - `rules/billing_rules.dart`（`BillingRules`）・`income/income.dart`（`IncomeCalc`）・`expense/expense.dart`（`ExpenseCalc`・`ExpenseKind`）・
    `forecast/forecast_engine.dart`（`ForecastEngine`・`CashEvent`）・`pending/pending.dart`（`PendingQueue`・`HomeNotice`・`DrawReflection`）
  - `household/keys.dart`（受け取り済み・払い済みなどのキー）・`pending/draw_ids.dart`（確認待ちの ID）・`rules/date_keys.dart`（intl の代わり）
- 移し方: 本文は AppState から**機械的に**切り出してそのまま移した（手で書き写さない）。変えたのは次だけ
  - 他の計算のクラスの名前に持ち主を付ける（`billing.isBillOf` など）・非公開の名前を公開にする（`_isBillOf`→`isBillOf` など）
  - `clockNow()` → 計算に渡した `now`（1 回の計算の中で「今」が変わらない）
  - `DateFormat('yyyy-MM')`・`('M/d')` → `monthKey`・`monthDay`（同じ形をテストで固定）、`TimeOfDay.fromDateTime(x).hour` → `x.hour`
  - 色（`cardColorOf`・`Colors.*`）→ 種類（`ExpenseKind`）。色は画面側の `expenseColorValueOf`（`card_styles.dart`）で付ける
- AppState: 移したメソッドは同じ名前・同じ引数の 1 行の委譲（`_calc.forecast.forecastMonths(count: count)` など）。
  呼ぶたびに今の値で `HouseholdData` を作る（数値・日時はその時点の値、コレクションは包むだけで写さない）。5,955 行 → 4,008 行
- ホームの確認待ち（`homeNotices`）の文言も PendingQueue に移した（予想の行の名前と同じく、規則と一緒に決まる文言のため）。
  画面の文言として ViewModel へ分けるかは Phase 5 で決める
- 検証: `flutter test` 694 成功（688＋直接試すテスト 6）・差分テスト 27 項目×120 件一致・解析の警告 0（info は 84 のまま）・Web ビルド成功
  - 直接試すテスト（`test/domain/household_calc_test.dart`）: 手計算の予想（休日の繰り下げ・ゲート）・確認待ちとゲートの違い・処理済み・
    読み取り専用・日付のキーの形・色。二重計上ゲートを壊すと失敗することを確かめた
  - 差分テスト 120 件の時間は移す前 56 秒・移した後 58 秒（同じ項目）でほぼ同じ（呼ぶたびに見え方を作る負担は小さい）
- 残り（4-4 以降）: 変更系（applyDraw など）・保存・取り込み・Gmail の作り直し・カレンダー連携・CSV は AppState のまま。
  `upcomingSchedule`・`balanceLedger`・`buildShiftFromWorkplace` など計算に近いものも残っている（4-6 の Repository と一緒に移す）

### 4-4 の記録（2026-12-18）
- 作ったもの:
  - `lib/data/services/key_value_store.dart`（`KeyValueStore`）: 端末の保存の入口。false も失敗（例外）。開くたびに
    `SharedPreferences.getInstance()` を取り直す（以前と同じ。テストの「再起動」で差し替えた保存先を使う）。4-5 の一部を先に作った
  - `lib/data/stores/persistence_engine.dart`（`PersistenceEngine`）: 一時保存 → 全キー → 一時保存と復旧点を消す、保存の列（直列化・まとめ）、
    復旧点の書き込み、取り込み失敗の書き戻し、空きを作ってからの 1 回のやり直し。`StorageIssue`・`StorageWriteFailure` もここ
  - `lib/data/stores/startup_recovery.dart`（`StartupRecovery`・`PersistedReader`）: 起動時の回復と、戻せなかった記録の値を優先する読み取り口
  - `lib/data/stores/import_gate.dart`（`ImportGate`・`DataLock`・`DataLockedException`）: 取り込みの鍵と世代・待ち合わせ・変更を断る
  - `lib/data/stores/household_store.dart`（`HouseholdStore`。126 行）: 上をつなぐ窓口。保存の状態（`storageIssue`・`recoveredOnStartup`・
    `uploadsBlocked`）と変更時刻（`issueStamp`）を持つ
  - `lib/domain/household/repair.dart`: 自己修復（`repairHousehold`・`migrateWorkplaces`・`cleanupInstallmentDuplicates`・
    `repairLoanBillingLinks`・`matchesInstallment`）。時計を読まない（勤務先の ID と色は呼び出し側から受け取る）
- 移し方: 本文はそのまま移した。AppState は同じ名前の公開 API（`storageIssue`・`acquireDataLock`・`runWhenEditable`・`issueStamp`・
  `repairData`・`kPendingWriteKey` など）を残し、中身は Store・domain を呼ぶだけ。4,008 行 → 3,621 行
  - 家計データそのもの・保存する値を作ること（`_persistedValues`）・読み込んだ値を入れること・取り込み中の正しい中身（`_lockSnapshot`）は
    AppState のまま（家計データを Store に移す 4-6・4-7 で移す）。**設計 §4.1 の `transact`・不変のスナップショット・リビジョンは 4-7**
  - 端末ごとの設定（ドライブ同期の状態・通知・表示の切り替え・自動バックアップの日時）の直接の書き込みは AppState に残した（家計データではない。4-5d で KeyValueStore へ寄せた）
- 直したこと（動作が変わる）:
  - ⚠️ **読込の途中の保存**（2026-12-18 に見つけた。本番 58d564a にもある）: ID が重なった旧データの明細を振り直すと、読込の途中で
    `saveData()` を呼んでいた。保存する値はその瞬間の全項目なので、まだ読んでいない残高・定期支払いなどが空の値で端末に書かれ、
    次に起動すると残高が 0 円になる（メモリは正しいので、その起動の間は気づけない）。変更前のコードで再現するテストを書いて確かめてから直した
    （`test/data/startup_writes_test.dart`。変更前は「期待 50000・実際 0」で失敗）。読み終えてから 1 回だけ保存する
  - Phase 2 の既知の例外 2 つ（一度きりの給料の移行・初回の既定のカード）を、読込の終わりに保存の列で書くようにした。
    変更時刻は付けない（以前の直接の書き込みと同じ）・自動バックアップも予約しない（空のデータでその日のバックアップを使い切らないため）。
    一度きりの移行の済み印（端末ごとの印）は保存が成功してから書く。失敗したら印を書かず、次の起動でもう一度行う（`??=` なので結果は同じ）。
    初回の保存は読み終える前に待つ（以前も直接の書き込みを待っていた）。`architecture_test` の既知の例外の表は空にした
    - 💡 Phase 2 で「起動時のテスト 6 件の前提が変わる」と見送った理由: 済み印を保存と別に（待たずに）書くと、テストの準備で写した保存に
      印が入らず、再起動のたびに全量の保存が走って書き込みの回数がずれた。保存を待ってから印を書く形にして、既存の起動時のテストは全部そのまま通った
- テスト（35 件追加。694 → 729。既存のテストは変えていない）:
  - `test/data/household_store_test.dart`（19）: 書く順番・まとめ・false・空きを作るやり直し・回復不能は普通の保存で消えない・drain・
    起動時の回復（書き直し・回復待ち・壊れた記録・復旧点の照合 2 通り）・取り込み失敗の巻き戻し 3 通り・復旧点の失敗・端末の印の false
  - `test/data/import_gate_test.dart`（5）・`test/data/startup_writes_test.dart`（4）・`test/domain/repair_test.dart`（5）
  - `architecture_test`（2）: `lib/data/stores` の依存の向き、`SharedPreferences` を直接 import する場所の表（7 ファイル。4-5 で減らす）
  - 壊して確かめた: 済み印を保存の前に書く → 2 件失敗、回復不能を普通の保存で消す → 1 件失敗（戻すと通る）
- 検証: `flutter test` 729 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo` の両方）・差分テスト 27 項目×120 件一致・
  解析の警告 0（info 84 のまま）・Web ビルド成功（`main.dart.js` 6,249,318 → 6,253,463 バイト）
- 気づいたが今回は変えないこと（記録だけ）: 回復不能（記録が壊れていた）の間に普通の保存が成功すると、その起動の間は「回復不能」のままだが、
  一時保存が消えるので次の起動では正常に見える（以前から同じ動作）。取り込み直しを促す表示を起動をまたいで残すかは Phase 6 の同期の状態の表示と一緒に決める

### 4-5 の記録（2026-12-18〜）
- **4-5a メールの解析を `lib/domain/gmail` へ（動作は変えない）**
  - `lib/domain/gmail/mail_models.dart`: `MailKind`・`ParsedPayment`・`AmazonFact`・`PayPayTransferMail` をそのまま移した（`gmail_service.dart` から再 export。
    既存の import のままで使える）。新しく `MailText`（1 通のメールの件名・スニペット・本文・受信日時。本文は読むときだけ取り出す）
  - `lib/domain/gmail/mail_parser.dart`: `MailParser(now)`。カード別の解析（`parseCardMail`）・Amazon の材料（`parseAmazonMail`）・銀行の引落確定
    （`parseBankMail`）・楽天/メルカリ/メルカード・日付と金額の抽出、Amazon の突き合わせ（`amazonPaymentsOf`。`_fetchAmazon` の後半をそのまま移した）
  - 💡 解析の中で読んでいた `DateTime.now()`（年の無い日付の年・日付が読めない明細の代わり）は、取得の始めに 1 回だけ読んで `MailParser` に渡す。
    同じ取得の中の明細はすべて同じ「今」で解析される（以前は 1 通ごとに読んでいた。違いは取得にかかる数秒だけ）
  - `gmail_service.dart` は 1,819 → 1,144 行。取得・キャッシュ・Gmail の型から `MailText` を作るところ（`_mailText`）・入金と PayPay の取得は残した
  - 確かめたこと: 移す前のコードを一時的にそのまま残し、同じ架空のメール 46 通（三井住友 7・PayPay 4・楽天 2・メルカード 3 の件名×本文を
    プレーン/HTML の 2 通り、銀行 3、Amazon 7）を両方に通して結果が一致することを確かめた（日付の無い明細の「今」の時刻だけが違う。上の 💡 のとおり）。
    一時的なコードは消した
  - `test/domain/mail_parser_test.dart`（23）: 手で決めた期待値で、三井住友（クレジット/デビット/Vポイントペイ/Amazon・宣伝は本文を読まない・
    取引の目印が無ければ 0 件）、PayPay（速報/通常/請求）、銀行（明細ごと・全角の金額・カード名の対応・予定日が無いとき）、Amazon の材料 4 種と
    突き合わせ（キャンセル・注文の金額を優先・分割発送・デジタル）、文字の正規化
  - 検証: `flutter test` 752 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,253,463 → 6,254,340 バイト）
  - 見つけた以前からの不具合（4-5a では直さず、次のコミット「メールの解析の不具合 2 つ」で直した）:
    1. 銀行の引落確定で、明細の「内容」に括弧が無いと、次の明細まで「内容」として読み込む（本文の改行を空白にまとめてから
       `[^\n（(]+` で読むため、改行で止まらない）。カード名を取り違え、後ろの明細が消える
    2. 年の無い日付（「12月28日」）の年の決め方が 1 月だけ外れる（「先月から 12 か月」のつもりが、1 月に読むと 12 月を今年の 12 月にする）。
       また、過去 2 年分の取得では「今」を基準にするので、古いメールの年がずれる
- **メールの解析の不具合 2 つを直した**（4-5a の次のコミット）
  - 銀行: 「内容」を括弧・次の明細（◆・引落金額）・口座引落予定日の手前で止める。⚠️ 実際の銀行メールの書式は確かめていない
    （本人のメールは読んでいない）。括弧のある書式では結果は前と同じで、括弧の無い書式のときだけ正しくなる直し方にした
  - 年の無い日付: 基準を「今」から**メールを受け取った日時**に替え、1 月に受け取った 12 月の日付を去年にする
    （「先月から 12 か月」の窓を 1 月にも効かせた）。普段の取得（受け取ってすぐ解析）では前と同じ結果
  - 解析キャッシュを `saved_gmail_msg_cache_v2` に上げた。前の `v1` は読み込み時と「取り込み直す」で消す（`_retiredCacheKeys`）。
    番号を上げると、次の取得で期間内（先月 1 日から）のメールの本文を取り直す（設定の「取り込み直す」と同じ動き）
  - テスト: `mail_parser_test` に 5 件（直す前のコードで 4 件が落ちることを確かめた。窓の両端の 1 件は前後で同じ）、
    `test/gmail_cache_version_test.dart`（2。読み込み時の掃除を外すと落ちることを確かめた）
  - 検証: `flutter test` 759 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・解析の警告 0（info 84 のまま）
- **4-5b Google の認証と Gmail API を `lib/data/services/google` へ（動作は変えない）**
  - `google_auth_service.dart`（`GoogleAuthService`）: トークンの保存と使い回し・拒否されたトークン・リダイレクト方式・静かな取り直し・
    スコープの確認と要求・診断・ドライブとカレンダーの API の作成。`gmail_service.dart` の該当行をスクリプトで切り出した（手で書き写していない）。
    変えたのは `@override` を外したこと・`_authClient` を公開（`authClient`）にしたこと・403（スコープ不足）で使う `markScopeMissing()` だけ
  - `gmail_api.dart`（`GmailApiService`）: 30 回/秒のペース配分・混雑時の再試行・ページング（上限で止めたかを返す）・本文の並列取得
    （取れなかった件数を返す）・件名/本文/受信日時の取り出し。取りこぼしの数え方（`lastFetchFailures` など）は `GmailService` に残した
  - `google_auth_recovery.dart`・`google_redirect_auth*.dart` も同じ場所へ移した（`git mv`。中身は同じ）
  - `GmailService.instance` は窓口として残し、認証は委譲するだけ（画面・同期・テストはそのまま）。取得の組み立てと解析キャッシュは
    `GmailService` に残る（4-6 で Repository へ）。`gmail_service.dart` は 1,193 → 570 行
  - ⚠️ 認証の保存は今も SharedPreferences を直接使う（移しただけ。4-5d で KeyValueStore へ寄せる）
  - `architecture_test` の表: `DateTime.now()` は場所が変わっただけで合計は同じ（gmail_service 16 → 6・認証 8・Gmail API 2）。
    SharedPreferences を直接使う場所に認証を足した（gmail_service はキャッシュだけ）
  - 検証: `flutter test` 759 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,256,303 バイト）
- **4-5c ドライブとカレンダーの API を `lib/data/services/google` へ（動作は変えない）**
  - `drive_backup_file.dart`: `DriveSnapshot`（ファイルの中身）・`DriveStore`（読み書きと認証の窓口。テストの偽物が実装する）・
    `GoogleDriveStore`（appDataFolder の `pocket_maid_backup.json` を探す・読む・書く）。`drive_sync.dart` から切り出し、
    `GmailService.instance` 経由だった認証を `GoogleAuthService.instance` に直接向けた（窓口は委譲だけなので同じ動き）。
    どちらが新しいかの判定（`decideSyncState`）と競合の扱いは `drive_sync.dart` に残した（再 export するので import はそのまま）
  - `calendar_api.dart`（`GoogleCalendarApi`）: 専用カレンダーの用意（保存した ID の確認・同じ名前の再利用・作成）・予定の作成/更新
    （消されていたら作り直す）・削除・エラーの案内。`GoogleCalendarSync` は何を書き出すか（シフト・予定・お金の予定）と、作った予定の
    ID の記録（取り込み中は待つ・取り消されていたら作った予定を消す）だけを持つ
  - ⚠️ ドライブとカレンダーはネットワークを使うのでテストが無い（以前から）。切り出しはスクリプトで行い、diff で確かめた
  - 検証: `flutter test` 759 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・解析の警告 0（info 84 のまま）
- **4-5d 端末の保存を KeyValueStore に寄せる**
  - `KeyValueSession` に `getBool`・`contains`・`tryPut`・`tryRemove`（例外を投げず、できたかを返す）を足した。
    失敗をどう扱うかを使う側が書き分ける:
    - 表示・通知の設定（AppState の `_saveDeviceSetting`）: 保存できなくても画面の値は変えたまま、続き（画面の更新・カレンダーの書き直し）を
      止めない。⚠️ 以前は例外のときに続きが止まっていた（false のときは黙って続いていた）。保存できなければ次の起動で前の値に戻る（以前と同じ）
    - ドライブ同期の記録（`_saveDriveSyncState`）: false も失敗（例外）。⚠️ 以前は false を見落として「最新」にしていた。今は保存・取り込みが
      失敗として返る（次の同期で、そろっていないと判定されて選び直せる＝安全側）
    - Google のトークン・連携の印・専用カレンダーの ID・解析のキャッシュ: `tryPut`（以前と同じく失敗は無視。写しなので取り直せる）。
      カレンダーの ID は、以前は保存の例外で「カレンダーを用意できない」になっていたが、今は名前で探せたなら使う
  - SharedPreferences を直接 import するのは `key_value_store.dart` と、画面と一緒に Phase 5 で作り直す 3 つ（画面ロック・Gemini の API キー・
    シフト表の読み取りの名前）だけ（`architecture_test` の表を 8 → 4 に）
  - ⚠️ 画面ロックの暗証番号の保存は、false を見落とす（以前から）。保存できなかったのに設定できたように見えうる。Phase 5 で画面と一緒に、
    失敗を知らせる形にする（記録だけ。今回は変えない）
  - ⚠️ 表示・通知の設定の保存の失敗は知らせない（以前から）。Phase 6 の「この端末の保存」の状態表示で扱いを決める
  - テスト `test/data/device_settings_test.dart`（7）: put と tryPut の違い・設定の保存が false/例外でも止まらない・同期の記録が false なら
    「最新」にしない。壊して確かめた（設定の catch を外す → 2 件失敗、同期の記録の失敗を黙る → 1 件失敗。戻すと通る）
  - 検証: `flutter test` 766 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・解析の警告 0（info 84 のまま）・Web ビルド成功
    （`main.dart.js` 6,257,073 バイト）

### 4-6 の記録
- **進め方の判断（2026-12-18）**: 設計の 4-6（Repository）は Store の取引（`transact`）を使う前提だが、`transact` と家計データの正本は
  4-7 の予定だった。Repository が書き換える先が無いので、**正本と `transact`・`revision` を先に作る（4-6a）**。不変のモデル（4-7）とは
  分けた（不変にしなくても、正本を 1 か所に置いて書き換えの入口を `transact` に絞れば、Repository は作れる。不変にするかは
  Repository が揃ってから、変更の箇所を数えて 4-7 で決める）
  - ⚠️ Gmail・ドライブ・カレンダーの同期の Repository（設計 §5 の `GmailSyncRepository` など）は Phase 6 で作る。自動同期（§6）で
    取得・反映の流れを作り直すので、4-6 で移すと 2 回移すことになる。4-6 では家計データを変える側（明細の作り直しの反映など）だけを移す
- **4-6a 家計データの正本を Store へ（動作は変えない）**
  - `lib/domain/household/household_state.dart`（`HouseholdState`）: 保存・書き出しする家計データの全 49 項目。`view()` で計算に渡す
    読み取り専用の見え方（`HouseholdData`）を作る（以前の AppState の `_householdData()`）
  - `lib/domain/household/household_codec.dart`（`HouseholdCodec`）: 保存キー（`toStorage`＝以前の `_persistedValues`）・読込（`readStorage`＝
    `_loadDataInner` の家計データの部分）・書き出し（`toExport`＝`exportJson` の中身）・取り込み（`readExport`＝`_importJson`）。
    本文はスクリプトで移し、`s.` を付けただけ。読込で見つけたこと（重複 ID の振り直し・初回の既定のカード）は戻り値で返し、保存するかは
    AppState が読み終えてから決める（以前と同じ）。一度きりの給料の移行は端末の印を見るので AppState に残した
  - `HouseholdStore`: 正本（`state`）・`revision`（家計データが変わるたびに増える。画面だけの通知では増えない）・`commit`（以前の
    `saveData` の中身）・`transact`（取り込み中なら始める前に断る → 変える → 保存の列 → 通知。何も変えなければ `tx.unchanged()`）・
    `afterCommitSucceeded`（保存が成功したあと。AppState は 1 日 1 回の自動バックアップの予約を渡す＝以前の `saveData` と同じ）
  - AppState: 家計データの項目は同じ名前の転送（`List<Payment> get payments => _h.payments;` と、以前に代入できた項目は setter も）。
    宣言の位置・コメントはそのまま。画面・テストは変えていない。3,622 → 3,125 行
  - 保存の入口の検査（`architecture_test`）: 家計のキーの文字列を持ってよいのは `household_codec.dart` だけ（AppState も持たない）
  - テスト（18 件）:
    - `test/domain/household_codec_test.dart`（8）: 全項目に値を入れた家計データが保存・書き出しの両方で往復して変わらない／
      `HouseholdState` の全項目が 4 つの形すべてに出てくる（ソースの検査。書き出しに入れない 2 項目＝変更時刻・カレンダーの自動書き出しは
      明記した例外）／初回の既定のカード・空の表なら戻さない・重複 ID の振り直し・古いバックアップの読み方。
      壊して確かめた（保存から財布を外す → 2 件失敗、取り込みから目標の年月を外す → 2 件失敗。戻すと通る）
    - `test/data/household_store_test.dart`（+6）: 取引の保存・通知・リビジョン、何も変えないとき、取り込み中は中身を実行せず断る、
      例外のとき、保存の失敗が漏れない・成功したときだけ後の処理、`markModified: false`
    - `test/data/revision_test.dart`（4）: AppState の入口ごと（読込・変更・何も変えない操作・保存のやり直し・取り込み）
  - 検証: `flutter test` 784 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,259,320 バイト）

- **4-6b Repository の枠と、シフト・勤務先・予定・やること**
  - 抽象: `lib/domain/repositories/shift_repository.dart`（`ShiftRepository`）・`calendar_item_repository.dart`（`CalendarItemRepository`）。
    実装: `lib/data/repositories/shift_repository_local.dart`・`calendar_item_repository_local.dart`（公式の例の名前の付け方 `XxxRepositoryLocal`）。
    今の結線は AppState（`late final` で Store を渡す）。Phase 5 で `lib/app/providers.dart` へ
  - 本文は AppState の同じ名前のメソッドから移した。家計データは `transact` の中でだけ変える（取り込み中は始める前に断る）
  - **外部への副作用（カレンダーへの書き出し・給料日の予定の作り直し）は AppState に残した**。Repository は「消したシフト・予定」
    「消した給料日の予定の記録」を返し、AppState がそれを見てカレンダーの予定を消す（Repository は外部を知らない）。
    勤務先を消すときの給料日の予定の記録（`specialCalendarIds`・`Sigs`）の片付けは、家計データなので同じ取引の中で行う
  - 保存するかどうかは以前と同じにした（何も無い日のシフト・予定を消しても保存する／位置の無い変更・同じ ID の無い勤務先の変更・
    取り消すものが無い取り消しは保存しない）。画面が先に 1 件の中身を書き換えてから保存を頼む使い方を壊さないため
  - 変えたこと（2 つ。どちらも取り込み中・空の操作でだけ違う）:
    - ⚠️ 画像から読み取ったシフトのまとめての登録（`addShiftsBatch`）に、取り込み中の断りが無かった。取り込み中に呼ばれると、
      保存の安全網でシフトは巻き戻るのに、カレンダーには予定を書いていた。今は始める前に断る（画面は取り込み中は覆われているので、
      ふつうは起きない）
    - 繰り返し入力（`addShiftsBulk`）で 1 日も当てはまらなかったときは保存しない（以前は何も変わらないのに保存して変更時刻が進み、
      ドライブへの保存が起きていた）
  - 検査（`architecture_test`）: Repository は `transact` だけで変える（`commit`・`write`・`saveData`・`bumpRevision`・端末の保存を
    使わない）・domain の抽象を実装する・抽象は `abstract interface class` だけ。壊して確かめた（`toggleTodo` を `commit` で保存 → 失敗）
  - テスト `test/data/shift_repository_test.dart`（11）: 日付のキー・保存とリビジョン・まとめての追加（空は何もしない）・取り消しは
    そのシフト自体で探す・何も無い日を消しても保存する・変更で ID を引き継ぐ・勤務先を消すと紐づくものだけ消す（`wp-1` と `wp-10` を
    取り違えない）・予定の日の移動・取り込み中は 14 の変更すべてを断って何も変えない
  - AppState 3,125 → 3,033 行
  - 検証: `flutter test` 797 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,262,778 バイト）

- **4-6c カード・明細**
  - 抽象 `lib/domain/repositories/card_repository.dart`（`CardRepository`）・実装 `lib/data/repositories/card_repository_local.dart`。
    明細の追加・支払い済み・ゴミ箱（削除・戻す・完全に消す・空にする）・メモ・Amazon の付け替え・請求の月・カード名の変更/まとめ・
    引落日・締め日・カードを外す・画像・分割の金利の 15 個。AppState の同じ名前のメソッドは 1 行で呼ぶだけ
  - domain に移したもの（`lib/domain/household/keys.dart`）: Amazon 明細の頭 `amazonSourcePrefix`・`isAmazonSourceId`、
    「同じカード・同じ日・同じ額の本物の明細があるか」の `hasRealChargeLike`（付け替えと Gmail の作り直しの両方が使う。
    AppState の `_hasRealChargeLike` はこれを呼ぶ。作り直しは 4-6f で移す）
  - Store に `transactAndSave`（保存の完了まで待つ取引）を足した。画像の設定は保存に失敗したら前の画像に戻して false を返す
    （以前と同じ）ので、保存の結果が要る。取り込み中の断りは呼んだ時点で投げる（`transact` と同じ）
  - 保存するかどうかは以前と同じ（無い ID の削除・戻す・メモ・付け替え、同じ名前への変更は保存しない。他は保存する）
  - 変えたこと（2 つ）:
    - カード名の変更/まとめは 2 回保存していた（`saveData` と、中身が同じ `_saveCardPaymentDays`）。1 回にした。
      保存する中身は同じで、変更時刻の発行が 1 回減るだけ。`_saveCardPaymentDays` は使う所が無くなったので消した
    - 画像の保存に失敗して戻すとき、取り込みが始まっていたら戻さない（取り込みが中身を置き換えるので戻す意味が無い。
      以前は鍵を確かめずにメモリを書き換えていた）
  - テスト `test/data/card_repository_test.dart`（9）: ID とメモの空白・ゴミ箱と墓石（完全に消しても墓石は残る）・無い ID は
    保存しない・メール由来のメモを sourceId で覚える/忘れる・Amazon の付け替えと記録のみへの戻し・請求の月・締め日の範囲と
    カードを外しても明細は残る・画像の保存の成功/失敗（失敗したら前の画像に戻る）・取り込み中は 15 の変更すべてを断って何も変えない。
    カード名の変更の行き先は既存の `test/card_alias_test.dart` が全部固定している（AppState 経由で通る）
  - AppState 3,033 → 2,817 行
  - 検証: `flutter test` 806 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,266,042 バイト）

- **4-6d 分割・定期・ローン・予定支出**
  - 抽象 `lib/domain/repositories/commitment_repository.dart`（`CommitmentRepository`）・実装 `lib/data/repositories/commitment_repository_local.dart`。
    分割（足す・変える・消す・明細から移す）・定期（足す・変える・支払い方法・消す）・ローン（足す・変える・消す・請求元の紐づけ/外す）・
    予定支出（足す・消す・変える・払い済みの印）の 17 個。AppState の同じ名前のメソッドは 1 行で呼ぶだけ
  - **予定支出の「払った」（`payPlannedExpense`）と取り消し（`unmarkPlannedExpensePaid`）は移していない**。確認待ちと同じ ID で
    `applyDraw`・`skipDraw`・入出金の取り消しを使うので、残高の Repository と同じ取引にする（4-6e）
  - 分割の規則（最低金額・手数料無料・金利・月額の見込み）を `lib/domain/rules/installment_rules.dart` へ移した。以前は
    `card_styles.dart`（Flutter の色の置き場）にあり、Repository から使えなかった。`card_styles.dart` は同じ名前を再 export するので
    画面の import はそのまま。AppState の `interestRateOf`・`effectiveRateFor`・`installmentPlanOf` はこれを呼ぶだけ
  - ローンを足す・変えるときの銀行確定の紐づけの照合は、起動時・取り込み時と同じ `repair.repairLoanBillingLinks`（同じ取引の中）
  - 保存するかどうかは以前と同じ（二重の分割・無い ID の定期・分割できない明細・カード払いだけのローンへの紐づけは保存しない）
  - 変えたこと（1 つ）: 明細を分割へ移すとき、中で分割を足す処理も保存していたので 2 回保存していた。1 回の取引にした
    （保存する中身は同じ。変更時刻の発行が 1 回減るだけ）
  - 気づいたこと（直していない）: 請求元の紐づけは「口座払いの返済も口座払いの頭金も無いローン」を断るが、頭金の払い方の既定は ''（口座）
    なので、頭金の無いカード払いのローンにも紐づけられる。画面はカード払いのローンに紐づけを出していないので今は起きない。
    頭金があるか（`hasDownPayment`）で判定するのが正しそうだが、推測で直さない（実際のデータで困った記録が無い）
  - テスト `test/data/commitment_repository_test.dart`（10）: 月額の手計算（15%・12%・Amazon の 3 回無料）・二重の分割は足さず保存もしない・
    明細から移すと墓石（重複判定キー・sourceId）を残して 1 回だけ保存・移せない明細・同じ分割があれば明細だけ外す・定期の開始月を
    月初にそろえる・ローンの値をそろえて銀行確定と紐づける・請求元の紐づけ（別名・表記の揺れでも他のローンから外す）・
    予定支出を消すと払い済みの記録も消す（`id1` で `id10` を巻き込まない）・取り込み中は 17 の変更すべてを断って何も変えない。
    壊して確かめた（sourceId の記録を外す → 失敗、払い済みの記録の消し方を ID の前方一致にする → 失敗）
  - AppState 2,817 → 2,666 行
  - 検証: `flutter test` 816 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,268,984 バイト）

- **4-6e 残高・入出金・確認待ち・給料・予定入金・PayPay・予算・目標**
  - 抽象 `lib/domain/repositories/balance_repository.dart`（`BalanceRepository`・26 個）と `budget_repository.dart`（`BudgetRepository`・2 個）。
    実装 `lib/data/repositories/balance_repository_local.dart`・`budget_repository_local.dart`。AppState の同じ名前のメソッドは 1 行で呼ぶだけ
    （まとめて引く・まとめて確認は、確認待ちの一覧を AppState が計算して渡す）
  - **確認待ちの「処理済みなら何もしない」判定は取引の中**（`_applyDraw`・`_skipDraw`）。CLAUDE.md の「判定は AppState」を書き換えた
  - デビットの畳み込み（`_foldDebits`）・手で書いた残高の「済み」（`_markDebitsAccounted`）・履歴の記録（300 件まで）・ATM のキーは
    Repository の private の手順にした。デビットの判定・予想の基準日・勤務先は lib/domain の計算（`HouseholdCalc`）を呼んだ時点の値で使う
  - 以前は保存するメソッドを入れ子で呼んでいた（入金 → 実給料の記録、入金通知・給料 → 入金、予定支出の払った → 確認、
    まとめて引く → 1 件ずつ引く）。中身を private の手順にして **1 回の取引・1 回の保存** にした（保存する中身は同じ）
  - 変えたこと（保存の回数のほかに 2 つ。どちらも以前はメモリだけ変えて保存していなかった）:
    - 入金通知を 0 円で反映したとき、通知を処理済みにしたのに保存していなかった（入金の処理が 0 円で保存せずに戻っていた）。
      今は保存する。画面は 0 円以下を断るので、ふつうは起きない
    - 予定支出の「もう残高に入っている」で、確認待ちが既に処理済み（まとめて確認など）のときは払い済みの印だけを付けて保存していなかった。
      今は印を付けたら保存する（戻り値は以前と同じく「確認待ちを処理したか」）
  - 性能: デビットの畳み込みは以前、明細 1 件ごとに計算全体（`HouseholdCalc`）を 2 回作っていた。今は 1 回の畳み込みに 1 回
  - AppState の残りの片付け: 使わなくなった private の転送（記録のキー・確認待ちの ID）を消した。4-6a で項目を転送にしたとき、
    setter が次の項目の説明の下に入ってしまっていた 11 か所を、getter の直後に戻した（説明が正しい項目に付く）
  - **気づいたこと（直していない）**:
    1. 給料の入金を履歴から取り消すと、その勤務先の受け取り済みが **全部の月** で外れる（履歴の時刻は記録した時刻で給料日ではないので、
       消す月を決められない。最初の版から）。前に受け取った月が、確認待ち（`dueSalaries`）に戻ることがある
       （`salaryPaidThroughMonth` より後の月）。正しく直すには履歴に給料日を持たせる必要がある（失った情報は推測で作らない）。
       テストで今の動きを固定した（`balance_repository_test.dart`）。レビューで扱いを決める
    2. 「まとめて確認」（`skipAllDraws`）は処理済みの印だけを付け、予定支出の払い済み（`paidPlannedExpenseKeys`）を付けない
       （1 件ずつの「確認した」は付ける）。予想は予定支出を払い済みの印で外すので、残高を入力した日より後で今日までの予定支出は、
       確認待ちから消えるのに予想からは引かれ続ける。CLAUDE.md の「処理済みは予想からも外す」に反する。4-6e は動きを変えない移動なので、
       **次のコミットで別に直した**（下の「まとめて確認の不具合」）
  - テスト `test/data/balance_repository_test.dart`（18）: 同じ ID は一度だけ引く・確認済みは後から引けない・0 円は履歴に残さない・
    まとめて引く（処理済みを飛ばし 1 回の保存）・予定支出の払った/取り消し（残高・払い済み・処理済みが戻る）・デビットの畳み込み
    （基準日の当日は「後」に数える・二度と引かない）・手で書いた残高は畳み込まない・ATM と取り消し・過去の記録・給料の入金
    （労働月の実給料・受け取り済みを 1 回の保存）・入金通知と PayPay の着金と取り消し・入金通知の重複・PayPay の出金の掃除・
    予定入金・取り込み中は 26 の変更すべてを断って何も変えない。金額は手計算。壊して確かめた（処理済みの判定を外す → 4 件失敗、
    引く前の畳み込みを外す → 失敗、手で書いた残高で畳み込む → 失敗）
  - AppState 2,666 → 2,278 行
  - 検証: `flutter test` 834 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま）・
    Web ビルド成功（`main.dart.js` 6,274,922 バイト）

- **まとめて確認の不具合（4-6e の記録の 2）を直した**
  - 再現: `test/due_items_test.dart` の画面と同じデータ（11/20 に残高を入力・11/24 の予定支出 83,000 円）で「まとめて確認」すると、
    確認待ちは空になるのに 11 月末の予想が 133,000 円（正しくは 1 件ずつ確認したときと同じ 216,000 円）。確認済みの 83,000 円を
    もう一度引いていた。テストを先に書いて失敗を確かめた
  - 直し方: 「まとめて確認」（`BalanceRepository.skipDraws`）を 1 件ずつの「確認した」と同じ手順（`_skipDraw`）にした。
    何も変わらなければ保存しない（以前は何も無くても保存して変更時刻が進んでいた）
  - **既に保存されたデータの自己修復**: `repair.markHandledPlannedExpensesPaid`（`repairHousehold` から。読込と取り込みの両方が通る）。
    処理済みの予定支出の確認待ちに払い済みの印を付ける。処理済みの記録から決まるので推測ではない。消した予定支出のぶんは付けない
    （削除で払い済みの記録も消しているため）。何度走らせても同じ
  - テスト: `due_items_test.dart`（+2: まとめて確認でも 216,000 円・以前の版が残した記録を直すと 123,000 → 206,000 円）、
    `domain/repair_test.dart`（+1・既存の 1 件に追加）、`data/balance_repository_test.dart`（書き換え）。
    自己修復の呼び出しを外すと 2 件失敗することを確かめた
  - 検証: `flutter test` 837 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・回帰の記録（`test/regression/`）は変わらず・
    解析の警告 0（info 84 のまま）・Web ビルド成功（`main.dart.js` 6,275,329 バイト）

- **4-6f Gmail の作り直し・シフトの CSV・カレンダーの記録（家計データを変える入口を Repository だけにした）**
  - Gmail の作り直し: 照合の本体を `lib/domain/gmail/reconcile.dart`（`reconcileMailPayments`）へ移した（中身は以前のまま。
    請求の月・カード名のまとめは `BillingRules(s.view())`、分割との照合・ローンの紐づけは `repair.dart` の同じ関数）。
    反映は `CardRepository.reconcilePayments`（1 回の取引）。初回の全期間取得の印 `markGmailSynced` も同じ Repository へ。
    メールから読んだ明細の型 `MailPayment` は app_state.dart から再 export（gmail_sync.dart はそのまま）
  - シフトの CSV: 読み取り・給料の設定の推定（総当たり）・反映・書き出しを `lib/domain/shifts/shift_csv.dart` へ
    （`CsvImportResult` も。app_state.dart から再 export）。反映は `ShiftRepository.importShiftsCsv`（1 回の取引）。
    勤務先の ID と色は AppState から Repository に渡す（data・domain は Flutter の色を知らないので数値）
  - カレンダーの記録: 書き出した予定の ID（シフト・予定）・給料日と残高不足の予定の記録・自動書き出しの ON/OFF を
    `CalendarItemRepository` へ（`recordShiftCalendarId`・`recordEventCalendarId`・`recordSpecialEvent`・`forgetSpecialEvents`・
    `setCalendarAutoSync`）。作った予定を消すか（外部への副作用）は戻り値を見て呼び出し側（AppState・google_calendar_sync.dart）が決める
  - これで `saveData` を直接呼ぶのは AppState の読込・取り込み・保存のやり直しだけになった。`architecture_test` に検査を足した
    （lib のほかのファイルは呼ばない・AppState の中も 4 つのメソッドだけ）
  - 保存するかどうかは以前と同じ（Gmail の作り直しと自動書き出しの ON/OFF は変わらなくても保存する。CSV は 1 行も読めなければ保存しない。
    ID の記録は、そのシフト・予定がもうデータに無ければ保存しない。片付ける記録が無ければ保存しない）
  - 変えたこと（1 つ）: 自動書き出しを ON にしてカレンダーの権限が得られず OFF へ戻すとき、待っている間に取り込みが始まっていたら戻さない
    （以前は保存の安全網が取り込み前の中身へ巻き戻していた＝不具合の経路。カードの画像を戻すときと同じ扱い）
  - 見直したこと: 設計では Gmail の取得の組み立てとキャッシュも 4-6 で `GmailSyncRepository` にする予定だったが、**Phase 6 へ回した**。
    窓口の形が自動同期の決まり（1 回だけ走る・待ち時間・古い結果を捨てる・複数タブ）で決まるため（設計 §4.1 に記録）
  - ⚠️ 気づいたこと（直していない。Phase 6 で扱う）: Gmail の作り直しは何も変わらなくても保存し、明細の ID も毎回新しくなる。
    いまは手動・起動時の更新だけなので害は小さいが、5 分ごとの自動更新にすると、変わらないのに変更時刻が進んでドライブへ上げ直す。
    自動同期では「作り直しの前後で中身（ID を除く）が同じなら保存しない」を足し、ID を引き継ぐかを決める
  - テスト: `data/card_repository_test.dart`（+4: 1 回の取引で作り直す・墓石と分割へ移した明細は戻さない・変わらなくても保存する・
    初回の印は 1 回だけ。取り込み中の断りに 2 つ追加）、`data/shift_repository_test.dart`（+7: CSV の 1 回の取引・重複でも保存・置き換え・
    読めなければ保存しない・カレンダーの記録 3 つ。取り込み中の断りに 7 つ追加）、`architecture_test.dart`（+1）。
    作り直しの中身は既存の `amazon_payment_test`・`bank_bill_month_test`・`loan_billing_link_test`・`card_alias_test`・
    `payment_note_test` などが AppState を通して確かめている（変更なしで成功）
  - 壊して確かめた（どれも失敗することを確認して戻した）: 墓石の照合を外す・初回の印を毎回保存する・読めない CSV でも保存する・
    同じ中身の別のシフトに予定の ID を付ける・AppState の公開メソッドから saveData を呼ぶ・google_calendar_sync.dart から saveData を呼ぶ。
    ⚠️ 作り直しで Amazon 明細を記録のみに戻すとき、カード名を Amazonマスター に戻す行・付け替えの記録を消す行を外しても
    `amazon_payment_test` が通っていた（記録のみの印と合計しか見ていなかった。以前からの見落とし）。カード名と付け替えの記録も確かめるように足し、
    どちらを外しても失敗することを確かめた
  - AppState 2,281 → 1,812 行
  - 検証: `flutter test` 849 成功・46 スキップ・失敗 0（UTC と `TZ=Asia/Tokyo`）・差分テスト一致・解析の警告 0（info 84 のまま・lib 50）・
    Web ビルド成功（`main.dart.js` 6,276,983 バイト）

### 4-7 の記録（不変のモデル — 判断: 不採用）
> ⚠️ **2026-12-23 に取り消した**（GPT 第 2 回レビュー A2）。今はモデルも見え方も不変。下の「GPT 第 2 回レビューの対応」を見る。
> 「書き換えの入口が 1 つなら不変にしても守れるものが増えない」が誤りだった（読み取りの側から正本を変えられた）。以下は当時の記録

- **数えたもの**（2026-12-18 の時点）: モデルの書き換えられる項目 47（final は 50）。家計データを書き換えるのは Repository（7 ファイル・
  モデルの項目への代入は簡易な検索で 19 か所）・自己修復（`repair.dart`）・Gmail の作り直し（`reconcile.dart`）・CSV（`shift_csv.dart`）だけ（4-6 で絞った）。
  そのもの（`identical`）で「まだデータにあるか」を判定している所が 3 つ（カレンダーの予定 ID の記録 2・まとめて足したシフトの取り消し 1）。
  画面がモデルの中身を直接書き換えてから保存を頼む所が 2 つ見つかった（ローンの変更・新しいローンの頭金、やることの変更）
- **不変にしない理由**:
  1. 設計で不変を求めた用途は、不変なしで満たせる。Undo は「逆の操作」の Command（設計 §9.4・§15 A3）で、前の状態の写しに戻す方式ではない。
     シミュレーション（§9.5）は計算の見え方（`HouseholdData`）に仮の明細を足した別のリストを渡せばよく、正本に書かない。
     「変わったか」は `revision`（取引で何も変えなければ上がらない）で分かる
  2. 書き換えの入口は既に 1 つ（Store の取引。`architecture_test` で固定）。不変にしても守れるものが増えない
  3. そのもの（`identical`）で判定している所は、`copyWith` で作り直すと意味が変わる（作り直したシフトに予定 ID が付かず、
     作った予定を消してしまう・二重に作る）。お金の計算とは別の所で静かな不具合を作る危険が大きい。品質と既存データの安全を優先する
  4. 12 種のモデル・49 項目を作り直す変更は、画面がモデルを持ち続ける所まで広く触る。差分テストのほかに守りが薄い
- **代わりに足した守り**:
  - 画面はモデルの中身を直接書き換えない: ローンの変更は `updateLoan(id, (l) => ...)`、やることの変更は `updateTodo(oldKey, id, (t) => ...)` に
    して、書き換えを Repository の取引の中で当てる（取り込み中なら当てずに断る）。新しいローンの頭金は `addLoan` に渡して 1 回の取引にした
    （以前は足したあとに `loans.last` を書き換えて 2 回保存していた）
  - 計算は家計データを書き換えない: 差分テスト（120 件）で、出力を全部求める前後の書き出しの形とリビジョンが同じことを確かめる。
    計算の見え方のコレクションは以前から変更できない包み（並べ替え・追加は例外になる）。壊して確かめた: 予想の計算の中で明細のメモを
    書き換える → 失敗（「出力を求めただけで家計データが変わった種」）。明細を並べ替える → 包みが例外にする
  - Phase 5 の決まり: 派生の値（予想など）は `revision` ごとに作り直す。見え方（`HouseholdData`）や計算のクラスを取引の外で持ち続けない
    （中のリストは正本と同じもの）。ViewModel の状態は不変のクラスにする（画面の状態。家計データのモデルとは別）
- **変えたこと**（画面の 2 か所）:
  - ローン・やることの変更: そのローン・やることがもう無ければ（取り込みで置き換わった・消された）書き換えを当てず、保存もしない。
    以前は古い入れ物を書き換えて保存していた（ローンは書き換えが消えるだけ、やることは消えたものを足し直していた＝別の端末で消したものが戻る）
  - 新しいローンの頭金: 保存 2 回 → 1 回。銀行確定との紐づけの照合も 1 回（何度走らせても同じ関数なので、結果は 2 回と同じ）
  - AppState の家計データの setter（`set payments(...)` など 23 個。正本 `HouseholdState` の項目をそのまま差し替える）に
    `@visibleForTesting` を付けた。テストの準備で使うだけで、`lib/` からは使っていない（使うと解析が警告を出す）。
    取引を通らずに中身を差し替えると、保存もリビジョンも進まない（Phase 5 で AppState ごと無くなる）
- テスト: `data/commitment_repository_test.dart`（+2: 頭金つきで足す・変える。取り込み中は書き換えを当てない）、
  `data/shift_repository_test.dart`（やることの変更を書き換え・無いものは保存しない）、`regression/parity_test.dart`（計算は書き換えない）、
  画面から通す `loan_dialog_test.dart`（+2: 頭金つきの追加が 1 回の保存・編集は同じローンを書き換える）と
  `todo_dialog_test.dart`（新規 2: 編集は同じやることを書き換える・消えたやることは足し直さず保存しない）
- 検証: `flutter test` 855 件成功・46 件スキップ（UTC と Asia/Tokyo）、`flutter analyze` 85 件（すべて info。`lib/` は 50 のまま。
  増えた 1 件は新しいテストの material の非推奨で、他のテストと同じ種類）、Web のビルド成功（main.dart.js 6,277,681 バイト）
- Phase 9 の性能の測定で再構築の量が問題になったら、構造共有を改めて検討する（そのときは identical の判定を ID に置き換えてから）

### 4-8 の記録（仕上げ — AppState に残る責務と行き先）
- 行数: AppState は調査の時点で 6,367 行（`docs/architecture-survey.md`）→ 2,281（4-6f の前）→ 1,812（4-6f）→ **1,731**（4-8）。
  計算・保存・Repository・Gmail の照合・CSV を外へ出した
- 4-8 で外へ出したもの（中身はそのまま。AppState は同じ名前で呼ぶだけ）:
  - 入出金の一覧（`balanceLedger`）・未登録のカード名（`unregisteredCardNames`）・直近の予定（`upcomingSchedule`）・
    シフトの定型（`recentShiftTemplates`）→ `HouseholdCalc`。勤務先からシフトを作る（`buildShiftFromWorkplace`）→ `IncomeCalc`
  - 計算の見え方（`HouseholdData`）に予定（`events`）と入出金の履歴（`balanceHistory`）を足した（変更できない包み）
  - 使われていない `hasPayment` を消した。テストだけが使う自己修復の 2 つ（`repairLoanBillingLinks`・`cleanupInstallmentDuplicates`。
    取引の外で正本を書き換える）に `@visibleForTesting` を付けた（アプリは `repairData` を通る）
  - テスト: `test/domain/household_calc_test.dart` +5（AppState を通さずに直接。未登録のカード名からローンの請求名を除く判定を消すと失敗する
    ことを確かめた）。AppState 経由のテスト（`balance_ledger_test` など）と差分テストの記録（入出金の履歴・直近の予定を含む）はそのまま一致
- **AppState に残る責務と行き先**（Phase 5 で AppState と provider パッケージを外す。設計 §11）:

| 残っているもの | 量（数えたもの） | 中身 | 行き先 |
|---|---|---|---|
| 家計データの転送 | getter・setter と注釈で 100 行 | `payments` などの getter（正本 `HouseholdState` を指す）・テスト用の setter | Phase 5: Repository の Provider（`revision` で読み直す）。setter はテストの準備ごと Store へ |
| Repository への委譲 | 呼び出し 85 か所 | `addShift`・`applyDraw` などの変更系（取引は Repository の中） | Phase 5: ViewModel が Repository を直接呼ぶ |
| 計算への委譲 | 呼び出し 125 か所（約 160 行） | `forecastMonths`・`pendingDraws` など（`HouseholdCalc` を毎回作る） | Phase 5: 派生の Provider（`(revision, today)` で 1 回だけ計算。設計 §4.3） |
| 外部への副作用の段取り | 約 230 行 | シフト・予定の書き出し、給料日・シフト前・残高不足の通知（取り込み中は待つ・世代を比べてやり直す） | Phase 5-4: 中身を変えずに書き出しの部品へ移す（ViewModel が Repository の戻り値を渡す）。Phase 6: `SyncCoordinator` の下へ（自動同期と同じ決まりで 1 回だけ走らせる） |
| 端末の設定 | 6 項目 | 翌々月の表示・財布・背景・自動バックアップ・ドライブ同期・起動時のログイン | Phase 5: 端末の設定の Provider（端末ごと。Q4 のホームの並びと同じ置き場所）。保存の失敗を出すのは Phase 6 |
| ドライブ同期の状態 | 約 140 行 | 同期済みの時刻・相手の時刻・どちらが変わったかの判定（`decideSyncState`） | Phase 5-7: 中身を変えずに Provider の側へ。Phase 6: `DriveSyncRepository`＋`SyncCoordinator`（両方変わったら選ばせる・複数タブ） |
| バックアップ | 約 150 行 | 書き出し・自動バックアップ（ドライブ）・CSV | 書き出しの形は `HouseholdCodec` に済み。Phase 5-7: 中身を変えずに Provider の側へ。Phase 6: 自動バックアップを同期と同じ決まりに |
| 取り込み中の変更の停止 | 約 60 行 | `dataLocked`・`runWhenEditable`・`runWithDataLock`・`_ensureEditable` | 中身は Store の `ImportGate`。窓口は Phase 5 で Store の Provider へ |
| 保存・読込 | 約 200 行 | 読込（自己修復・初回の種・ID の振り直し・読み終えてから 1 回保存）・取り込み（復旧点）・保存のやり直し | Phase 5 の最後: 起動の手順（`bootstrap`）と Store へ。読込の途中で保存しない決まりはそのまま |

- 画面の決まり（Phase 5 で ViewModel にするまで）: 画面は AppState の同じ名前のメソッドを呼ぶ。家計データの setter（`@visibleForTesting`）は使わない
- 検証: `flutter test` 860 件成功・46 件スキップ（UTC と Asia/Tokyo）、`flutter analyze` 85 件（すべて info。`lib/` は 50 のまま）、
  Web のビルド成功（main.dart.js 6,278,045 バイト）

## Phase 5 の進め方（2026-12-18 に決めた小さな段階。各段階でテスト・解析・ビルドを通してコミット・push・CI）
AppState を根で渡して同じ Store・Repository を使いながら（橋渡し）、画面を 1 つずつ ViewModel へ移す。最後に AppState を外す（設計 §11）。
⚠️ 中身（お金の計算・保存・取り込みの鍵・外部への副作用の順番）は変えない。差分テスト・手計算テスト・画面のテストを毎回流す。
| 段階 | 内容 | 状態 |
|---|---|---|
| 5-1 | 土台: flutter_riverpod 3.5.0・根の `ProviderScope`（自動の再試行なし）・`lib/app/providers.dart`（時計・今・今日・AppState の橋渡し・Store・リビジョン・計算・Repository）・Store のリビジョンの通知・画面のテストの入口 `hostApp` | **済み**（下の 5-1 の記録） |
| 5-2 | 小さな画面から ViewModel へ（予算・ゴミ箱・推移・履歴・カードの設定・勤務先の一覧）。ViewModel の形（不変の状態・操作・Command）を決めて記録する | **済み**（下の 5-2 の記録） |
| 5-3 | 中くらいの画面（勤務先の編集・給料の期間・予定の編集・やること・内訳・入出金の履歴・Gmail） | **済み**（下の 5-3a・5-3b の記録） |
| 5-4 | カレンダー・シフトの入力・画像の読み取り。カレンダーへの書き出しの段取りを AppState から部品へ移す（中身は変えない） | 済み（5-4a・5-4b・5-4c。下の記録） |
| 5-5 | 支払い（明細・分割・定期・ローン・ATM・予定支出・入金のダイアログ） | 済み（5-5a＝カードのタブ・5-5b＝残りのタブと画面の枠・5-5c＝入金・引き落とし・給料のダイアログと予定支出・予定入金のシート。下の記録） |
| 5-6 | ホーム（数字・確認待ち・お知らせ）と設定（Google・ドライブ・バックアップ・表示・ロック・診断） | 済み（5-6a＝ホーム・5-6b＝カードの締め日／引落日とバックアップのシート・5-6c＝設定の画面の本体。下の記録） |
| 5-7 | 起動の手順（`lib/app/startup.dart`）・端末の設定・ドライブ同期の状態・バックアップ・読込と取り込みを AppState から移す（中身は変えない。自動同期の作り直しは Phase 6）。Store・Repository を Provider の側で作る | 完了（5-7c-2 まで。下の 5-7 の進め方と記録） |
| 5-8 | AppState と provider パッケージを外す・残りの端末の保存を寄せる・文書 → **GPT の中間レビューで止まる** | 済み（下の 5-8・5-8b の記録） |

### 5-1 の記録（土台）
- 依存: `flutter_riverpod: ^3.5.0`（解決は 3.5.0。`riverpod` 3.5.0・`state_notifier` 1.0.0・`material_ui` 1.14.0・`cupertino_ui` 1.1.8 が一緒に入る。
  `material_ui` を使うため、`pubspec.lock` の下限が Dart 3.13・Flutter 3.47 に上がった。CI と公開のビルドは stable 3.50.3 なので満たす）。
  ⚠️ この端末の Flutter（3.50.0）で `pub get` すると、SDK に固定された `clock` などの版もずれる。lock には Riverpod で増えた 5 つだけを足し、
  SDK の版のずれは入れていない
- 根: `ProviderScope(retry: noAutomaticRetry, overrides: [appStateProvider.overrideWithValue(appState)])` の下に今までの
  `ChangeNotifierProvider`（まだ移していない画面のため）。⚠️ Riverpod の既定は、失敗した Provider（`Exception`。`Error` は対象外）を
  最大 10 回まで自動で再試行する。再試行は Phase 6 のバックオフ 1 つに寄せるので無効にした（テストで既定との違いを確かめた）
- `lib/app/providers.dart`:
  - 時計 `clockProvider`（移行中は AppState と同じ時計）・今 `nowProvider`（分の始まりで読み直す。`refresh()` で今すぐ）・今日 `todayProvider`（日付が変わったときだけ変わる）
  - `householdStoreProvider`・`householdRevisionProvider`（Store の通知でリビジョンを写す。保存の状態や端末の設定だけの通知では変わらない）
  - `householdCalcProvider`: リビジョンか今（分）が変わったときだけ `HouseholdCalc` を作り直し、全画面で共有する。
    以前の AppState は呼ぶたびに時計を読んでいたので、時刻で変わる表示（終わったシフトを出さない など）が最大 1 分遅れる
  - Repository の Provider 6 つ（移行中は AppState と同じもの。ID の採番も同じ）
- Store: リビジョンが上がったら知らせる（`addRevisionListener`）。読込・取り込み・取引のどれで上がっても知らせる
- テストの入口 `hostApp(app, child)`（`test/support/test_app.dart`）: main.dart と同じ形で包む。画面のテスト 13 ファイルをこれに替えた
- テスト: `test/app/providers_test.dart`（9）: リビジョンは取引・取り込みで変わり、何も変えない取引・端末の設定では変わらない／破棄で
  Store の通知を外す／同じリビジョンでは計算を使い回し、予想は 1 回だけ作る／計算の答えが AppState と同じ（手計算 90,000 円）／
  今は分で進み、今日は日付が変わったときだけ／`refresh()`／自動の再試行をしない（既定ではする）。
  `architecture_test`: `lib/data` は Riverpod を import しない
- 検証: `flutter test` 870 件成功・46 件スキップ（UTC と Asia/Tokyo）、`flutter analyze` 85 件（すべて info。`lib/` は 50 のまま）、
  Web のビルド成功（main.dart.js 6,288,299 バイト。Riverpod で +10,254 バイト＝+0.16%）

### 5-2 の記録（小さな画面と ViewModel の形）
- 移した画面（`git mv` で履歴を残す）: 予算 `ui/features/budget`・ゴミ箱 `ui/features/trash`・推移と収支の履歴 `ui/features/history`・
  カードの金利 `ui/features/cards`・勤務先の一覧 `ui/features/workplaces`。それぞれ `view_models/` と `widgets/`
- **ViewModel の形**（これから移す画面もこれに合わせる）:
  - `NotifierProvider<XxxViewModel, XxxViewState>`。`build()` は `ref.watch(householdCalcProvider)` だけを見て、表示に要る値を
    **不変の状態**（`@immutable` のクラスか record。一覧は `listEquals` で比べる）に写す。中身が同じなら通知しない＝画面を作り直さない
  - 行はモデル（`Payment` など変更できるクラス）を持たず、表示に要る値だけをコピーする（画面がモデルを書き換えられない形）
  - 操作は ViewModel のメソッドで、Repository の Provider（`ref.read(xxxRepositoryProvider)`）に渡す。家計の規則は domain、保存は取引
  - 色・アイコン・文言の組み立ては View（ViewModel は `package:flutter/material.dart` を import しない）。例: 内訳の色は View で
    `expenseColorValueOf(kind, label)`
  - View は `ConsumerWidget`。状態は `ref.watch(xxxViewModelProvider)`、操作は `ref.read(xxxViewModelProvider.notifier)`。
    ⚠️ ダイアログを待つ操作は、待つ前に notifier を取っておく（待っている間に画面が閉じると `ref` は使えない）
  - **Command（実行中・失敗・完了）は非同期の操作から使う**: 5-2 の操作はどれも端末の中の取引（同期で終わる。取り込み中は画面ごと覆われる）
    なので、ふつうのメソッドにした。実行中・失敗を出す必要がある通信・画像の読み取りの操作（5-3 の Gmail から）で小さな Command を作り、
    取り消し（Phase 7）の逆の操作もその形に載せる
  - ⚠️ 移行の途中: 外部への副作用（カレンダーへの書き出し）がある操作は、5-4 で段取りを移すまで AppState を通す。（→ 5-4a で `CalendarExport` へ移した）
    勤務先の一覧は、まだ移していない編集画面（`Workplace` を受け取る）を開くときだけ `workplaceForEdit(id)` で渡す（5-3 で消す）
- 見え方（`HouseholdView`）に足した項目: `cardInterestRates`・`cardIcons`・`trashedPayments`（読み取り専用）。
  まだ見え方に出していない項目は `test/domain/household_view_test.dart` で固定した（足したら表も直す）
- 表示の小さな修正: カードの金利の画面の「2・3 回は手数料無料」を、分割の規則（`isInstallmentInterestFree`）と同じ判定にした。
  以前の画面は名前に `Amazon` を含むかだけを見ていて、「アマゾン」と書いたカードに出なかった（計算は前から規則どおりで、表示だけのずれ）
- テストの入口: `containerFor(app)`（`test/support/test_app.dart`。画面を作らずに ViewModel を読む）。
  💡 Riverpod は変わった Provider を **読まれたとき**（画面なら次のフレーム）に作り直す。テストでは `read` か 1 回待ってから確かめる
- テスト（`test/ui/features/` 6 ファイル・21 件）: 予算（今月の支出と予算の合わせ方・超過・0 で外す・同じ中身なら通知しない）／
  ゴミ箱（並び・戻すと墓石も外れる・完全に削除と空にするは墓石を残す）／推移（6 か月・前月比の差額と割合の四捨五入）／
  履歴（24 か月・内訳・凡例・年ごと。残高を書き直しても変わらない）／カードの金利（並び・「その他」を出さない・未設定 15%・
  読めない入力は 15%）／勤務先（並び・副題）、と 6 画面の画面のテスト（操作が保存まで届く・空にするは確認してから）。期待値は手で計算した額。
  わざと壊して落ちるのを確かめた: 予算に「予算だけ決めた内訳」を出さない／手数料無料の判定を名前の `Amazon` に戻す
- `architecture_test`: View は AppState・provider パッケージ・結線（`lib/app`）を import しない／ViewModel は画面の部品
  （material・widgets・cupertino・painting）・AppState・provider パッケージ・`lib/screens`・`lib/widgets`・ほかの機能を import しない
- 検証: `flutter test` 894 件成功・46 件スキップ（UTC と Asia/Tokyo。5-1 から +24）、`flutter analyze` 86 件（すべて info。
  増えた 1 件は新しい画面のテストの `package:flutter/material.dart` の非推奨＝ほかの画面のテストと同じ。`lib/` は 50 のまま）、
  Web のビルド成功（main.dart.js 6,345,656 バイト。5-1 から +57,357 バイト＝+0.9%。`ConsumerWidget`・`Notifier` などを初めて使ったため）

### 5-3a の記録（フォーム: 勤務先の編集・給料の期間・予定の編集・やること）
- 移した画面: 勤務先の編集と給料の期間（`ui/features/workplaces`）・予定の編集（`ui/features/events`）・やること（`ui/features/todo`）
- **フォームの形**（5-2 の形に足す）:
  - 入力中の値は View の `State` に置く（入力のたびに家計データの通知を起こさない）。ViewModel は最初の値（不変の
    `XxxDraft`）・入力の検査・保存・削除を持つ。⚠️ 最初の値は開いたときに 1 回だけ読む（自動の同期などで家計データが
    変わっても、入力中のフォームを上書きしない）
  - 画面ごとの ViewModel は `NotifierProvider.autoDispose.family`（引数は ID。新規は null）。画面は `build` で watch して
    開いている間だけ保つ。保存の結果は「入力の不足の理由（文字）か null」で返し、画面が知らせる
  - 画面は ID で開く（`WorkplaceEditScreen(workplaceId:)`・`EventEditScreen(eventId:)`）。モデルを画面に渡さない
    （5-2 の `workplaceForEdit` は消した）
- **カレンダーへの書き出しを伴う操作**: `lib/app/calendar_linked_actions.dart` の `CalendarLinkedActions`
  （`calendarLinkedActionsProvider`）。勤務先の追加・変更・削除（給料日の予定）と予定の保存。Repository は外部への副作用を
  しない決まりなので、その段取りの窓口をここに置いた。⚠️ 中身はまだ AppState の同じメソッド（取り込み中は待つ・世代を比べて
  やり直す。中身は変えていない）。5-4 で段取りを AppState の外へ移し、この実装を差し替える（ViewModel は変えない）→ 5-4a で差し替えた
- ID の採番を Repository に足した: `ShiftRepository.newWorkplaceId`・`CalendarItemRepository.newEventId`・`newTodoId`
  （移行中は AppState と同じ採番。やることの ID だけ以前は画面で `DateTime.now()` のマイクロ秒だった＝形が変わる。
  ID の中身を読むコードは無く、通知の番号は ID と無関係なので影響なし）
- やることの済みの切り替えは ID で探す（`toggleTodo(id)`）。以前は渡されたやること自体を書き換えていた（ViewModel は
  モデルを持たない）。もう無いやることは何もしない（保存しない。以前は切り離されたものを書き換えて保存していた）
- 見え方（`HouseholdView`）に `todos` を足した。`WagePeriod` を値で比べるようにした（変更できない値のクラス。
  同じ値の最初の値で画面に知らせないため）
- **不具合の修正（コードで確かめた）**: 予定を編集して保存すると、書き出したカレンダーの予定の ID（`calendarEventId`）を
  持たない予定を作っていた。カレンダーへの書き出しは ID が無いと新しく作るので、編集のたびに Google カレンダーに同じ予定が
  1 つずつ増え、前の予定が残っていた。保存のときに ID を引き継ぐようにした（テストで確かめ、外すと落ちるのも確かめた）。
  ⚠️ 既に増えてしまったカレンダーの予定は消していない（アプリはどれが重複かを記録していない。必要なら手で消す）
- 端末の通知の権限の確認（`NotificationService`）は、やることの画面から呼んだまま（Phase 6 で通知の Provider に寄せる）
- テスト: `test/ui/features/form_view_models_test.dart`（10）・`form_screens_widget_test.dart`（3）。既存の
  `todo_dialog_test`・`shift_repository_test`（ID での切り替え・無いものは保存しない）も通る
- 検証: `flutter test` 906 件成功・46 件スキップ（UTC と Asia/Tokyo。5-2 から +12＝足した 13・消した 1）、`flutter analyze` 87 件
  （すべて info。増えた 1 件は新しい画面のテストの material の非推奨。`lib/` は 50 のまま）、Web のビルド成功
  （main.dart.js 6,358,919 バイト。5-2 から +13,263 バイト）

### 5-3b の記録（内訳・入出金の履歴・Gmail と Command）
- 移した画面: 月ごとの収入・支出の内訳（`ui/features/breakdown`）・入出金の履歴（`ui/features/balance_history`）・
  Gmail 連携（`ui/features/gmail`）
- **内訳**: 以前は AppState を受け取る関数（`builder`・`detailBuilder` など 6 つ）を引数に持ち、収入の画面が組み立てていた。
  `BreakdownScreen(kind: BreakdownKind.income / expense)` にして、計算の選び方は ViewModel（`breakdownViewModelProvider`。
  `autoDispose.family`）に置いた。選んでいる月は ViewModel が持つ（家計データが変わっても選んだ月のまま）。
  収入の補足（総労働時間・見込み・実給料の入力）は収入の画面から内訳の画面へ移した（そこでしか使っていない）。
  支出の色は種類から View が決める（ViewModel は色を持たない）。収入の行に「うち分割払い」を出さないようにした
  （以前は勤務先名がカード名と同じなら出えた。分割は支出だけ）
- **入出金の履歴**: 並べるものは計算の `balanceLedger` 1 か所のまま。絞り込み・合計（絞り込みに関係なく全部の行）・
  取り消したあとの残高の案内・記録の追加の入力の検査（内容と金額。金額のカンマは読む）を ViewModel に置いた
- **不具合の修正（コードで確かめた）**: 「記録を追加」で書き足した行（残高は動かしていない）を取り消すと、ほかの行と同じく
  反映を打ち消していた。引き落とし 8,000 の記録を消すと残高が 8,000 増えた（100,000 → 108,000 を一時テストで確かめた）。
  `BalanceEntry.recordOnly`（記録だけの印）を足し、記録の追加で付け、取り消しでは行を消すだけにした（残高も基準日も動かさない）。
  画面も「記録のみ（残高は動かしていません）」「記録だけを消します。残高は変わりません。」と出す。
  ⚠️ 以前の版で書き足した行には印が無い（どの操作で作った行か分からないので推測で付けない）。その行の取り消しは以前のまま
  残高を動かす。印は付いた行だけ書き出す（残高を動かした行の書き出しの形は以前と同じ）。テスト: `balance_repository_test`
  （取り消し・印の読み書き・以前の行）・`balance_history_view_model_test`・画面のテスト。印の判定を外すと 2 件落ちるのも確かめた
- **Command**（`lib/ui/core/command.dart` の `CommandState`: 待機・実行中・失敗・完了）: 通信の操作の状態を ViewModel の
  不変の状態に持たせる。実行中は次の操作を受け付けない（ViewModel の `_run`）。完了の一言は View が一度だけ知らせる
  （`ref.listen`）。例外は「取得失敗: 理由」などの文言にする。端末の中で終わる操作には使わない（5-2 の決め）
- **Gmail 連携**: 操作の窓口 `lib/app/gmail_link.dart` の `GmailLink`（`gmailLinkProvider`）。ログイン・解除・連携の確認
  （`isUsable`）と、過去 2 年分の取り込み（普段の更新と同じ `syncGmail`。許可が無ければその操作の中で求めてもう一度）。
  実装は移行中の橋渡しで AppState を通す（Phase 6 の自動同期で差し替える。ViewModel は変えない）。テストは偽物に差し替える
  （Google には繋がない。`test/support/fake_gmail_link.dart`）。⚠️ 以前は解除しても画面が「連携中」のままだった
  （解除で保存したトークンは消える）。解除のあとに読めるかを確かめ直すようにした。画面を閉じても取り込みは続き、
  結果は捨てる（閉じた ViewModel に書かない。`ref.mounted`）
- テスト: `breakdown_view_model_test`（5。手計算）・`balance_history_view_model_test`（4。手計算）・
  `gmail_link_view_model_test`（9。Command を含む）・`medium_screens_widget_test`（10）・`balance_repository_test`（+2）。
  変異: 分割の額を外す・記録だけの判定を外す・実行中の判定を外す・解除の確かめ直しを外す、のどれでもテストが落ちるのを確かめた
- 検証: `flutter test` 936 件成功・46 件スキップ（UTC と Asia/Tokyo。5-3a から +30）、`flutter analyze` 88 件（すべて info。
  増えた 1 件は新しい画面のテストの material の非推奨。`lib/` は 50 のまま）、Web のビルド成功
  （main.dart.js 6,368,336 バイト。5-3a から +9,417 バイト）

### 5-4a の記録（カレンダーへの書き出しの段取りを AppState の外へ）
- `lib/app/calendar_export.dart` の `CalendarExport` に移した（AppState から約 320 行減った。中身は以前のまま）:
  給料日・残高不足の通知の予定（同時に 2 回走らせない・取り込み中は待つ・世代を比べてやり直す）、シフトの通知の書き直し、
  シフト・勤務先・予定の操作のうちカレンダーへ書き出すもの（シフトの追加・まとめて追加・取り消し・変更・削除、勤務先の追加・変更・削除、予定の保存・削除）
- `CalendarExport` は `CalendarLinkedActions` を実装する（5-3a の窓口の差し替え。ViewModel は変えていない）。
  `calendarExportProvider`・`calendarLinkedActionsProvider` は AppState が持つ同じ部品を返す（2 つ作らない。テストで同じものか確かめた）
- `CalendarSyncHook`（書き出し先の抽象）も同じファイルへ。`GoogleCalendarSync` は AppState ではなく `CalendarExport` を受け取る
  （記録・取り込み中の待ち・通知の分）。シフトの通知の決まり（`ShiftReminder`・`shiftReminderMinutes`・`kShortfallReminderMinutes`）は
  `lib/domain/rules/calendar_reminders.dart` へ（純粋な規則。AppState からは再 export するので既存の import のまま使える）
- ⚠️ 移行中: AppState が `CalendarExport` を作り、AppState の同じ名前のメソッドはここを呼ぶだけ（まだ移していない画面のため）。
  端末ごとの設定（シフトの通知・残高不足の通知）は AppState が持ち、関数で渡す（5-7 で端末の設定の Provider へ）。
  シフトの通知の設定を変えたときの書き直しの順（保存→知らせる→先のシフトを書き直す）は以前のまま
- テスト: `test/app/calendar_export_test.dart`（4。AppState を作らずに組み立てる・給料日の予定と ID の記録・自動の書き出しが OFF なら
  書き出さない・過ぎたシフトは書き直さない・Provider が同じ部品を返す）。既存の給料日・通知・取り込み中の待ちのテスト（`payday_calendar_test`・
  `calendar_alerts_test`・`import_lock_test`）はそのまま通る
- 検証: `flutter test` 940 件成功・46 件スキップ（UTC と Asia/Tokyo。5-3b から +4）、`flutter analyze` 88 件（すべて info。
  `lib/` は 50 のまま）、Web のビルド成功（main.dart.js 6,369,482 バイト。5-3b から +1,146 バイト）

### 5-4b の記録（カレンダー・シフトの入力）
- 移した画面: カレンダー（`ui/features/calendar`）と、シフト・予定を追加するシート・ダイアログ（`ui/features/shifts`。
  `lib/widgets/add_entry_sheets.dart` から移した）。ViewModel は `calendarViewModelProvider`・`shiftFormViewModelProvider`
  （追加・編集。引数は日とその日の何番目か）・`shiftTemplatesViewModelProvider`（履歴から追加）・`recurringShiftViewModelProvider`
  （繰り返し）。シート・ダイアログは AppState を受け取らない（`showAddShiftSheet(context, day)` など）。まだ移していない画面
  （収入・ホーム）からもそのまま開ける（中で `Consumer`・`ConsumerStatefulWidget` が ViewModel を読む）
- 入力からシフトを作る決まり（日をまたぐ・勤務先の給料の期間のスナップショット・時給は入力を優先・手動の名前）は
  `shiftFromInput` 1 か所にした（以前は追加・編集・繰り返し・履歴からで 3 か所に同じ処理があった）
- `CalendarLinkedActions` にシフトの操作（追加・まとめて追加・画像の登録と取り消し・変更・削除）と予定の削除を足した
  （実装は 5-4a の `CalendarExport`。中身は変えていない）。テストの偽物は `test/support/recording_calendar_actions.dart`
- **カレンダーの印**: 表示している月の前後（月初の 7 日前〜月末の 14 日後）の日の印を、データが変わったとき・ページを変えたときに
  まとめて作る（以前は日の表示ごとに 2 回ずつ計算し、給料日は 1 日ごとに 6 か月分の給料を計算していた）。給料日はまとめて求める
  `IncomeCalc.paydaysOnDays`（1 日ずつの `paydaysOnDay` と同じ結果。乱数の家計データ 20 件・前後 90 日で確かめた）。
  ページを変えたら表示している日を覚える（以前は覚えておらず、データが変わると選んだ日の月に戻った）。
  表示の切り替え（月・2 週間・週）のボタンが押しても変わらなかったのを直した（切り替えを受け取っていなかった）
- **不具合の修正（コードで確かめた）**:
  - 引き落としの詳細（カードの行を押したときの明細）が見出しの額と合わなかった。以前は「前の暦月の請求予定（billing）だけ」を
    並べていて、利用通知・手入力・締め期間（月末以外の締め日）・分割など合算するもの・休みでずれた引落（10/31 土 → 11/2 は
    9 月の利用）を見ていなかった（架空のデータで、楽天 11/27 の 29,400 円・月末払い 11/2 の 6,000 円・三菱 11/10 の 7,000 円の
    明細がどれも空になる）。domain に `ForecastEngine.cardBillDetailOnDay`（並びと額は `cardPaymentSummaryOnDay` と同じ
    `_billsOnDay` から作る。中身は月末締めなら `expenseDetailOf`、それ以外は締め期間の明細と合算するもの）を作り、画面はそれを出す。
    合計が見出しの額と一致することを乱数の家計データ 40 件・今日の 40 日前〜70 日後で確かめた（`test/calendar_draws_test.dart`）
  - その確かめで、支出の内訳の明細（`expenseDetailOf`）が、三井(OLIVE)の確定に含まれる Amazon の利用を並べていたのが分かった
    （合計は 0 円＝`paymentTotalsByCardOf` は除いている）。明細も同じ判定で除いた。額（合計）は変えていない
  - 手動で入れたシフト（勤務先なし）を編集すると先頭の勤務先が選ばれた状態で開き、そのまま保存するとその勤務先のシフトに
    変わっていた（名前・手当が入れ替わる。一時テストで「単発の手伝い → カフェ」を確かめた）。今は手動のまま開く。
    消した勤務先のシフトも手動として開く（以前は一覧に無い値を選んだ状態で開いていた）
- ⚠️ 未検証・残したこと: 締め日が月末以外の Amazon のカード（設定で締め日を変えた場合）は、三井(OLIVE)の確定に含まれるかを
  見ずに締め期間の利用を数える（`cardUsageInClosingPeriod`。月末締めの集計は除いている）。実際の Amazon のカードは月末締めで、
  締め日を変えたデータを見ていないので、額の計算は変えていない（Phase 5 のレビューで判断を仰ぐ）
- テスト: `calendar_shift_view_models_test`（8。手計算）・`calendar_screen_widget_test`（4）・`shift_form_test`（2 → 4。
  手動のシフトの編集・日をまたぐ勤務）・`calendar_draws_test`（+5。詳細の手計算・Amazon・乱数の一致 2 つ）。
  変異: 手動のシフトの選び方を以前に戻す・ページを変えても印を作り直さない・期間の終わりの日を含めない・合算するものを詳細から外す・
  Amazon の判定を外す、のどれでもテストが落ちるのを確かめた
- 検証: `flutter test` 959 件成功・46 件スキップ（UTC と Asia/Tokyo。5-4a から +19）、`flutter analyze` 91 件（すべて info。
  足した画面のテストの非推奨 3 件。`lib/` は 50 のまま）、Web のビルド成功（main.dart.js 6,382,211 バイト。5-4a から +12,729 バイト）

### 5-4c の記録（画像からシフトを読み取る画面）
- 移した画面: `lib/screens/shift_image_import_screen.dart` → `ui/features/shifts/widgets/shift_image_import_screen.dart`
  （シフトの入力の一つなので shifts の機能に置いた）。ViewModel は `shiftImageImportViewModelProvider`（引数は最初の年月。
  日は落とす。閉じたら入力も読み取りの結果も捨てる＝autoDispose）。読み取りの状態（実行中・失敗の理由）は `CommandState`
- 読み取りの窓口 `ShiftImageReader`（`lib/app/shift_image_reader.dart`、`shiftImageReaderProvider`）: この端末の中で読む・
  Gemini で読む・Gemini のキーがあるか・読み取る人の名前（端末にだけ残す `local_shift_person_name`。以前と同じキー。
  `KeyValueStore` を通す＝SharedPreferences を直接使う場所から画面を外した）。Gemini の失敗は `ShiftReadFailure` にして返し、
  ViewModel は Gemini の型を知らない。テストは偽物（`test/support/fake_shift_image_reader.dart`）に差し替える
  （以前の画面にあったテスト用の引数 `testImage`・`testResult` は消した）
- 置き場所を移したもの（中身は変えていない）: 読み取り結果の検証・重複の判定（`lib/shift_image_import.dart`）と
  カレンダー形式の画面の読み取り（`lib/shift_calendar_ocr.dart`）を `lib/domain/shifts/` へ（`dateKey` → `dayKey`。同じ形）。
  端末の文字読み取り（web/ocr.js を呼ぶ `ocr_digits*.dart`）は `lib/data/services/ocr/` へ。service は domain を import しない
  決まりなので、JSON の文字列をそのまま返し、読み方は domain の `OcrPage.fromJson` にした。⚠️ 形が違う・位置の欠けた語は
  以前と同じく失敗（＝1 件も登録しない）。読み飛ばしにはしていない
- Gemini のキーとモデルの設定のシート（`showGeminiSettingsSheet`）は設定の画面からも開くので `lib/widgets/gemini_settings_sheet.dart`
  に分けた。⚠️ まだ `GeminiClient` を直接使う（5-7 で端末の設定と一緒に ViewModel へ移す）。シートを閉じたら ViewModel が
  キーの有無を確かめ直す
- 決まりは以前のまま（画面の文言・順番・見た目も変えていない）: 画像は JPEG・PNG・WebP・8MB まで／勤務先が無ければ読めない／
  端末で読んで何も無ければ警告を理由に出す／画面の月が違えばその月に合わせる／重複は既定で外し「すべて選ぶ」でも選ばない／
  直したら重複を確かめ直す／時給が無い・休憩が空欄・1 件も選んでいなければ登録しない／閉じた後に返ってきた結果は使わない／
  登録の「元に戻す」は登録したものだけ消す
- ⚠️ 気づいたが変えていないこと（Phase 7 の UI で見る）: 狭い画面では、選んだ画像（最大 260px）の下にボタンが隠れ、
  Gemini で読んで失敗したときの理由は上の方（勤務先の下）に出るので、下までスクロールしていると見えない（以前から同じ）
- テスト: `shift_image_import_view_model_test`（15）・`shift_image_import_test` の画面（3 → 7。読み取り中に閉じる・Gemini の名前・
  キーが無い・失敗の理由）・`shift_calendar_ocr_test`（+2。`OcrPage.fromJson`）。変異: 登録できない状態でも登録する・直しても重複を
  確かめ直さない・「すべて選ぶ」で重複も選ぶ・名前を整えずに送る・位置の欠けた語を読み飛ばす、のどれでもテストが落ちるのを確かめた
- 検証: `flutter test` 979 件成功・46 件スキップ（UTC と Asia/Tokyo。5-4b から +20）、`flutter analyze` 92 件（すべて info。
  `lib/` は 51＝分けた Gemini のシートの material の非推奨 1 件）、Web のビルド成功（main.dart.js 6,385,999 バイト。5-4b から +3,788 バイト）

### 5-5a の記録（支払い管理の「カード」タブ）
- 支払い管理の画面（`lib/screens/payment_screen.dart`）は 5 つのタブを 1 つの画面で持っているので、タブごとに移す。
  まずカードの明細のタブを `ui/features/payments/widgets/card_payments_tab.dart`（View）と `cardPaymentsViewModelProvider`
  へ移した。残りのタブ（分割・定期・ローン・ATM）と画面の枠（上のゴミ箱・請求名の印）は 5-5b で移す。＋ボタンはタブに応じて
  `showAddCardUsageDialog`（`cardUsageFormViewModelProvider`）を開く
- 明細の 1 行（`PaymentRow`）は `lib/widgets` から `ui/features/payments/widgets` へ移し、モデル（`Payment`）の代わりに値を写した
  `PaymentLine`（Amazon の付け替え・分割ができるかも行に持つ）を受け取るようにした。分割の見込みの表示は
  `InstallmentPlanPreview` に分けた（分割払いの編集＝5-5b でも使う）
- 絞り込み（月・カード・並び・引落確定・検索）は ViewModel が持つ。⚠️ 以前は画面がまとめて持っていたので、ほかのタブへ行って
  戻っても残っていた。タブの中身は切り替えると捨てられるので、カードのタブを生かしておく（keep alive）。テストで確かめた
  （入力欄にフォーカスがあるとそれだけで生き残るので、外してから確かめる。外さないと keep alive を消してもテストが通っていた）
- 合計・「うち分割」は計算の `paymentListTotals` のまま。どの引き落としに入るかは押したときだけ求める（`drawOf`。以前と同じ式）
- **直したこと**:
  - 「カードの利用を追加」で金額が空・読めないと 0 円の明細ができていた → 保存せず「利用額を入力してください」を出す
    （桁区切りの「1,500」も読む。マイナスは以前どおり入れられる）
  - 支払済みの切り替え（`CardRepository.togglePaid`）が、画面に出した後に取り込み直し・削除で消えた明細だと例外になっていた
    （`firstWhere`）→ ほかの明細の操作と同じく何もしない
- テスト: `card_payments_view_model_test`（13。手計算: 12 月の合計 9,200＋分割 3,000、楽天で絞ると 6,200＋3,000、
  三井で 3,000＋0、引落確定を出すと 19,199＋3,000、11 月は 9,500＋0 など）・`payment_tabs_test`（+2。タブを移っても絞り込みが残る・
  金額が空なら保存しない）・`payment_row_test`（行の型を変えた）。変異: keep alive を外す・金額の確かめを外す・検索中も分割を足す・
  引落確定を常に出す・`togglePaid` を `firstWhere` に戻す、のどれでもテストが落ちるのを確かめた
- 検証: `flutter test` は UTC・Asia/Tokyo とも 994 件成功・46 件スキップ（5-4c から +15＝ViewModel 13・画面 2）。`flutter analyze lib/ test/` は 94 件（lib 53。+2 は新しい View 2 つの material の import の info。warning 0）。`flutter build web --release` 成功（main.dart.js 6,388,748 バイト。5-4c から +2,749）

### 5-5b の記録（支払い管理の残りのタブ・画面の枠・請求名の対応づけ）
- 分割・定期・ローン・ATM のタブを `ui/features/payments/widgets/{installments,subscriptions,loans,withdrawals}_tab.dart`（View）と
  それぞれの ViewModel（`installmentsViewModelProvider`・`subscriptionsViewModelProvider`・`loansViewModelProvider`・
  `withdrawalsViewModelProvider`）へ移した。画面の枠（`PaymentScreen`）も `ui/features/payments/widgets/payment_screen.dart` へ移し、
  上のバーの印（請求名の未確認・ゴミ箱の件数）だけを `paymentScreenBadgesProvider` から見る。＋ボタンはタブに応じて各タブの
  `showAdd…Dialog` を開く。これで支払い管理の画面は AppState を見ない
- 「メールの請求名を確認」のシート（設定からも開く）を `lib/widgets` から `ui/features/payments/widgets/billing_link_sheet.dart` へ移し、
  `billingLinkViewModelProvider` にした（候補の並びは「似ている名前を先に」を安定に。以前は `List.sort` で同じ扱いの順が保証されなかった）
- ローンのダイアログの見込み（月額・支払総額・総額・完済予定）は `LoansViewModel.preview` が保存後に予想で使う `Loan` の計算そのもので出す
  （以前と同じ。`loan_dialog_test` がそのまま通る）。入力欄の値は `LoanInput`（文字のまま）で渡し、読み方（空欄は 0、返済日は 27）は
  ViewModel 1 か所。編集の保存は以前と同じ値を取引の中で当てる（返済日は 1〜31 に収める。頭金の支払方法を頭金なしでも保存する癖も以前どおり）
- 行はモデルを持たず値を写す（`InstallmentLine`・`SubscriptionLine`・`LoanLine`・`WithdrawalLine`）。定期の支払い方法の判定は
  `subscriptionMethodKindOf`（口座振替・手動・カード）
- **直したこと**（入力の確かめ。理由は ダイアログの下に印と文字で出す＝`FormErrorLine`）:
  - 分割払いの追加: 品名・総額が空、回数が空（以前は 1 回として保存）でも保存できた → 品名・総額（1 円以上）・回数（2 回以上。編集と同じ）を確かめる
  - 定期支払いの追加: 名前・金額が空、支払日 0 日・40 日でも保存できた → 名前・金額（1 円以上）・支払日（1〜31）を確かめる
    （💡 計算は日付を月末に丸めるので金額はずれないが、一覧に「毎月40日」と出ていた）
  - ATM の引き出し: 金額が空でも口座も財布も動かない 0 円の記録が残った → 金額（1 円以上）を確かめる
  - 分割・ローンの編集: 開いている間に同期・取り込みで消えていると、分割は例外（`firstWhere`）、ローンは黙って何もしなかった →
    何も変えずに「削除されています」と出す
  - 分割の編集で、カードが空・「その他」の分割を開くと、選べない値がカードの欄に入っていた（デバッグでは assert）→ 未選択にして選んでもらう
- **変えていないこと（レビューで判断してほしい）**: 手入力の「分割払いを追加」は金利 0 で月額を出す（総額÷回数）。編集すると
  カードの金利で計算し直すので、追加と編集で月額が変わる。「総額」に手数料を含めて入れる使い方もありうるので、推測で直さない
- テスト: `payment_tabs_view_model_test`（20。手計算: 分割の手数料 3,600・テストカード 12% で 6 回＝6,360、ローンの残り 49 回・残債 490,000・
  完済 2030-12、初回だけ違う契約の 50 円×2、頭金つきの総額 1,200,000 など）・`payment_tabs_test`（+4。分割・定期・ATM の確かめ、
  開いている間に消えたローン）。変異: 総額の確かめ・支払日の範囲・ローンが消えたときの確かめ・ATM の 0 円・候補の並び・返済日の丸め・
  編集の最初のカード、のどれを外してもテストが落ちるのを確かめた
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,018 件成功・46 件スキップ（5-5a から +24＝ViewModel 20・画面 4）。`flutter analyze lib/ test/` は 99 件（lib 58。+5 は新しい View 5 つの material の import の info。warning 0）。`flutter build web --release` 成功（main.dart.js 6,399,962 バイト。5-5a から +11,214）

### 5-5c の記録（入金・引き落とし・給料のダイアログ、予定支出・予定入金のシート）
- ⚠️ 2026-12-20 に作業用のコンテナが入れ替わり、push する前の 5-5c の作業が消えたので作り直した（push 済みの 5-5b までは無事）。
  同じ日に main へ README の書き直し（ad71c70）が入って PR が衝突したので、main を取り込んだ（7419f19。衝突は
  `test/payday_calendar_test.dart` の 1 か所で、両方とも同じ直し＝時計を渡す、だった）。この端末の Flutter は CI と同じ 3.50.3 になった
- `lib/widgets/deposit_dialog.dart` → `ui/features/balance/widgets/balance_dialogs.dart`、
  `lib/widgets/planned_{expense,income}_sheet.dart` → `ui/features/planned/widgets/`（`git mv` で履歴を残した）
- 入金のお知らせ・手入力の入金・引き落としの確認（1 件・シート・まとめて）・給料の入金確認は、操作の窓口 `balanceActionsProvider`
  （`BalanceActions`）を通す。💡 入金の前に引き落としを 1 件ずつ確かめてから入金へ進む（`confirmDrawsBeforeDeposit`）など、
  ダイアログを続けて開くので、画面ごとの ViewModel ではなく 1 つの窓口にした。呼ぶたびに今の計算（`householdCalcProvider`）を読み、
  値を持ち続けない。上の関数（`show…`）は根の `ProviderScope` から読む（`ProviderScope.containerOf(context, listen: false)`）
- 「口座から引き落とし」のシートは `drawSheetProvider`（残高・確認待ちの行・推定と説明の言葉）を見る。処理すると取引でリビジョンが上がり、
  シートは自分で描き直す（以前は `setLocal` で手で描き直していた）
- 予定支出・予定入金のシートは `plannedExpensesViewModelProvider`・`plannedIncomesViewModelProvider`。行は値を写す
  （`PlannedExpenseLine`・`PlannedIncomeLine`）。同じ日の並びは ID の順にした（`List.sort` は安定ではない）
- 「入力した残高に含まれているか」の言葉は `drawReflectionTextOf`（以前の `drawReflectionText(appState, r)`）。言い回しは変えていない
- ダイアログの入力の誤りの印 `FormErrorLine` を `lib/ui/components.dart` へ移した（5-5b では支払いの画面の中に置いていた）
- **直したこと**（どれも、以前は画面は壊れずに金額や記録が黙って変わる形だった）:
  - 引き落としの確認の金額: 負の額（-500 など）を受け付け、「残高から引く」で残高が増えた。読めない文字は黙って見込みの額で引いた →
    空なら見込みの額、負・読めないものは欄の下に理由を出して先へ進まない（0 円は以前どおり受け付ける）
  - 給料の入金確認: 金額が空・0 のまま「受け取った」を押すと、残高は増えずに受け取り済みになり、給料が予想から消えた →
    1 円以上を求める（もう残高に入っているなら「もう残高に入っている」を選ぶ。説明は以前から画面に出ている）
  - 予定支出の追加・編集: 内容・金額が空だと「保存」を押しても何も起きず、理由が出なかった → 理由を出す。金額の桁区切り（30,000）も読む
  - 予定支出・予定入金の編集: 開いている間に同期・取り込みで消えていると、予定支出は例外（`firstWhere`）、予定入金は黙って閉じた →
    何も変えずに「削除されています」と出す
- 変えていないこと: 二重に引かない判定（`applyDraw`・`skipDraw` は処理済みなら何もしない）は `BalanceRepository` の取引の中のまま。
  まとめて引けるのは「まだ入っていない見込み」のものだけ。入金の前の確認で「あとで」を選ぶとそこで止まる。文言・ボタンの並びも同じ
- テスト: `balance_planned_view_model_test`（26。手計算: まとめて引く 83,000＋10,000＝93,000 → 残高 107,000、お知らせから給料 5,000
  （10/6 の 5 時間×1,000）→ 205,000、予定支出を払って 200,000−80,000＝120,000・取り消して戻る、毎月の予定支出の次回 12/10 → 払うと 2027-01-10、
  予定入金の受け取り 211,000 など。画面 4 つ: 引き落としの負の額・給料の空欄・予定支出の空の保存・入金の前の確認で「あとで」なら止まる）。
  既存の `draw_reflection_test`・`due_items_test`・`planned_expense_paid_test` は `hostApp` で包んで新しい呼び出しにした（期待値は変えていない）。
  変異: 負の額・給料の 0 円・まとめて引く対象・出金の初期値・シートの「見込み」の判定・予定支出／予定入金が消えたときの確かめ・払い済みの判定・
  ダイアログの金額の読み方（2 つ）・入金の前の確認の「あとで」、の 12 か所のどれを外してもテストが落ちるのを確かめた
  （「あとで」で止まることは以前からテストが無かったので、画面のテストを足した）
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,044 件成功・46 件スキップ（5-5b から +26＝ViewModel 22・画面 4）。`flutter analyze lib/ test/` は 98 件（lib 57。−1 は支払いの画面の中の `form_error_line.dart` を消した分の material の import の info。warning 0）。`flutter build web --release` 成功（main.dart.js 6,405,603 バイト。⚠️ Flutter が 3.50.0 → 3.50.3 に変わったので 5-5b の 6,399,962 とは直接比べられない）。CI は 5-5b（2071d6e）・main の取り込み（7419f19）とも成功

### 5-6a の記録（ホーム）
- `lib/screens/income_screen.dart` → `ui/features/home/widgets/home_screen.dart`（`IncomeScreen` → `HomeScreen`）、
  `lib/widgets/home_{sections,cards}.dart` → `ui/features/home/widgets/`（`git mv` で履歴を残した）
- ViewModel はカードごとの小さな Provider（どれも autoDispose。状態は `==` で比べる）。別のカードの値だけが変わったときは描き直さない
  （💡 以前は `context.watch<AppState>()` で、何か 1 つ変わるとホーム全体を作り直していた）:
  - `home_view_model.dart`: 画面の枠（読み終えたか・最初の案内・確認待ちの件数）・いまの残高・月末の見込み・その根拠（月ごと。`family`）・
    収支の内訳・足りない日・次の引き落とし・最低残高までの内訳・お金の操作の印、と操作の窓口 `homeActionsProvider`（残高・財布・目標・請求の月）
  - `home_notices_view_model.dart`: 確認待ち・今日と直近の予定。`home_guides_view_model.dart`: 扶養の壁・目標貯金・固定費・予算オーバー・年間サマリー
  - どれも `householdCalcProvider`（予想の行 1 か所）から写すだけ。月末の見込み・根拠・収支の内訳・次の引き落とし・最低残高は同じ行から作る
- 端末の設定の橋渡し `lib/app/device_settings.dart`: `deviceSettingsProvider`（財布を出すか・翌々月を出すか）と `householdLoadedProvider`
  （保存データを読み終えたか）。中身は AppState を写し、変更も AppState を通す（保存の仕方は今のまま）。5-7 で実装だけを差し替える
- 財布の現金は計算に使わない（口座の予想に入れない）ので家計データの見え方（`HouseholdData`）に無い。ViewModel は Store の正本から読む
- 保存とドライブ同期の知らせ（`StorageStatusBanner`・`DriveSyncBanner`）は `lib/widgets/status_banners.dart` に分けた。保存の状態・同期の状態・
  ドライブからの取り込みがまだ AppState にあるので、それまで provider パッケージで AppState を見る（ホームの View は AppState を import しない
  規則なので features の外に置いた）。移すのは 5-7
- 確認待ちの行はモデル（`Payment`・`Workplace`）を持たずに値を写す（`HomeNoticeRow`・`BankBillChoice`）。確認待ちの一覧・月末の見込みの根拠の
  シートは、開いたまま最新を出す（以前は開いたときの値のままで、処理しても一覧に残って見えた）
- **直したこと**（どれも、以前は画面は壊れずに金額や記録が黙って変わる形だった）:
  - 口座の残高・財布の現金の書き直し: 空・読めない入力・桁区切り（12,000）を 0 円として保存し、残高が黙って 0 になった →
    欄の下に理由を出して保存しない。桁区切りは読む。負の数は以前どおり受け付ける（口座の残高がマイナスのことはある）
  - 目標貯金: 空・読めない入力で保存すると目標額が 0 になり、目標が黙って消えた → 理由を出して保存しない（0・負も受け付けない）。
    消すのは「目標を削除」だけ。目標額だけあって年月が無い古いデータでも、以前どおり金額を入れて開き「目標を削除」を出す
  - 請求の月を選ぶ: 選んでいる間に取り込み・削除で銀行確定が無くなっていても、その明細のキーで記録を書いていた →
    ID で今の明細を探し、無ければ何も書かずに「見つかりませんでした」と出す
  - 月末の見込みの根拠の並び: `List.sort`（安定ではない）で同じ日の並びが決まらなかった → `linesByDate`（同じ日は作った順）。
    固定費の見直しの同じ金額の並びは ID の順にした
- 変えていないこと: 文言・カードの並び（狭い画面は縦 1 列、広い画面は左右 2 列）・色・読み終えるまで金額を出さないこと。
  確認待ちの金額の表記（`-¥`）は以前のまま（表記をそろえるのは Phase 8）
- テスト: `home_view_model_test`（33。手計算: いまの残高 200,000−1,500＝198,500、11 月末 198,500＋5,000−30,000＝173,500、
  12 月末 173,500−50,000＋4,000−12,000＝115,500、底は 12/28 の 115,500（その後の 1/25 の入金は内訳に入れない）、残高 40,000 なら
  12/5 に −36,500・12/28 に −44,500 で足りない、目標 300,000（2027-05）は残り 6 か月・ペース −58,000・予測 −148,000・必要月額 16,667、
  扶養の壁は 103 万まで 1,021,000、年間の支出 43,500 など。画面 4: 残高の空の保存・目標の空の保存と削除・目標が無いときは削除を出さない・
  請求の月の選択と「あとで」）。既存の `home_screen_test`・`screenshots/capture_test` は `HomeScreen` と新しい呼び出しにした（期待値は変えていない）。
  変異: 残高の桁区切りの読み方・残高／財布を 0 円で保存・目標の 0 円・2 週間の境目・翌々月の設定・根拠の起点の月・足りない日の印・
  底より後の入出金・財布の読み先・最初の案内の判定・請求の月の明細の探し方・固定費の並び・目標の有無・給料が無い年の壁・壁の手前 5 万円・
  ダイアログが閉じないこと・削除の出し分け・端末の設定の変更の通知、の 19 か所のどれを外してもテストが落ちるのを確かめた
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,077 件成功・46 件スキップ（5-5c から +33＝ViewModel 29・画面 4）。`flutter analyze lib/ test/` は 101 件（lib 58。5-5c のコミットの時点を同じ手順で数え直すと 99 件で、+2 は新しい `status_banners.dart` と `home_view_model_test.dart` の material の import の info。warning・error 0）。`flutter build web --release` 成功（main.dart.js 6,422,356 バイト。5-5c から +16,753）。CI は 5-5c（d1aa14b）成功

### 5-6b の記録（カードの締め日・引落日のシートと、データのバックアップ）
- 設定の画面（1,439 行）は中身が多いので 2 つに分けた。5-6b は、設定の画面の中にあったシートとダイアログを機能のフォルダへ移す:
  - カードの締め日・引落日（一覧・締め日／引落日／アイコンの変更・名前を変える／まとめる・一覧から外す・未確認の請求名・カードの追加）→
    `ui/features/cards/widgets/card_days_sheet.dart`（`showCardDaysSheet`）と `view_models/card_days_view_model.dart`
    （一覧 `cardDaysProvider`・操作 `cardDaysActionsProvider`）。追加・変更・外すとシートは自分で描き直す（以前は `setLocal`）
  - データのバックアップ（JSON・CSV の書き出し、JSON・CSV の取り込み、コピー／貼り付け、自動バックアップからの復元）→
    `ui/features/backup/widgets/backup_sheets.dart`（`showBackupSheet`・`showRestoreBackupSheet`）と `view_models/backup_view_model.dart`
- 書き出し・取り込みの窓口 `lib/app/data_transfer.dart`（`dataTransferProvider`）。移行中の橋渡しで、実装は AppState を通す
  （全置換の取り込みは鍵・復旧点・保存の完了まで待つ＝`importJson` のまま）。5-7 で実装だけを差し替える。テストでは偽物に差し替えられる
- 書き出すファイル名の時刻はアプリの時計（`clockProvider`）にした。`DateTime.now()` を読む箇所が 1 つ減ったので、
  `architecture_test` の許可から設定の画面の行を外した
- 設定の画面（`lib/screens/settings_screen.dart`、654 行に）は、まだ AppState を見る。本体の移行は 5-6c（下の記録）
- **直したこと**（どれも、以前は画面は壊れずに設定が黙って変わる形だった。締め日・引落日は予想の引き落とし日と請求の月を決める）:
  - カードの追加: 読めない締め日・引落日を黙って既定（31・27）にし、範囲外（45 など）は 1〜31 に丸めていた。空白だけの名前のカードも作れた。
    登録済みの名前を入れると、そのカードの締め日・引落日を黙って上書きした → 理由を出して閉じない
  - 締め日・引落日の変更: 読めない入力は黙って今の日のまま「保存」で閉じ、範囲外は丸めていた → 理由を出して閉じない。
    開いている間に一覧から外していると、保存で外したカードが戻ってきた → 書かずに「一覧から外されています」と出す
- 変えていないこと: 文言・並び・確認（まとめる・外す・全置換の取り込み・復元は必ず確認）・アイコンの保存（日を保存してから、
  失敗したら元のアイコンのまま知らせる）・貼り付けの取り込みに確認が無いこと（ボタンに「全置換」と書いてある）
- テスト: `card_days_backup_test`（20。ViewModel 11: 一覧の順と月末締め・未確認の請求名の件数、追加の空白の除去、追加の誤り 10 通りで何も変えない、
  変更と誤り、外したカードが戻らない、名前の変更／まとめるの判定と付け替え、一覧の表示名、CSV の取り込みの言葉、ファイル名の時刻、
  JSON の書き出し → 別の端末で全置換・壊れた JSON は何も変えない、CSV の同じシフトのスキップ。画面 9: 一覧、追加の誤りと追加、
  締め日の誤りと変更、まとめるの確認とキャンセル、外すの確認とキャンセル、コピー用の書き出し、貼り付けの取り込みの失敗と成功、
  復元の確認とキャンセル、自動バックアップが無いとき）。変異: 空の名前・登録済みの名前・日の範囲（上と下）・外したカードの確かめ・
  名前の空白・まとめる／外す／復元の確認・シートの描き直し・一覧の表示名・CSV の言葉・ファイル名の時計・バックアップが無いとき、
  の 14 か所のどれを外してもテストが落ちるのを確かめた。⚠️ ファイルを選ぶ操作（JSON・CSV の取り込み、アイコンの画像）は
  テストで動かせないので、取り込み・保存の中身を ViewModel のテストで確かめた
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,097 件成功・46 件スキップ（5-6a から +20）。`flutter analyze lib/ test/` は 104 件（lib 60。+3 は新しいシート 2 つとテストの material の import の info。warning・error 0）。`flutter build web --release` 成功（main.dart.js 6,426,518 バイト。5-6a から +4,162）。CI は 5-6a（86526e1）成功

### 5-6c の記録（設定の画面の本体）
- `lib/screens/settings_screen.dart` → `ui/features/settings/widgets/settings_screen.dart`（`git mv`）。`SettingsScreen` は `ConsumerWidget`。
  ViewModel `view_models/settings_view_model.dart`: 状態 `settingsProvider`（端末の設定・ドライブ同期の記録・カレンダーへの自動連携。
  自動連携は家計の設定＝全端末で共有なので、リビジョンが変わったときだけ読み直す）、Gemini の行の説明 `geminiSummaryProvider`、操作 `settingsActionsProvider`
- 窓口（`lib/app`。どれも移行中の橋渡しで、実装は AppState・今のサービスを通す。テストでは偽物に差し替える）:
  - `device_settings.dart`: 端末の設定に、背景・シフトの通知・残高不足の通知・自動バックアップ（と最後の時刻）を足した。
    ホームの残高のカードは「財布を出すか」だけを `select` で見る（背景など別の設定が変わっただけでは描き直さない）
  - 新しい `drive_link.dart`: ドライブ同期の記録 `driveSyncSettingsProvider`（ON/OFF・起動時のログイン・最後にそろえた時刻）、
    明示の操作 `driveLinkProvider`（同期の状態の確認・置き換える・上書きする）、同期の本体 `driveSyncProvider`（テストでドライブの窓口を差し替える）
  - 新しい `device_notifications.dart`: 端末の通知（許可を求める・残高不足を知らせる）。設定の画面は `NotificationService` を直接呼ばなくなった
    （既知の課題「View から NotificationService」のうち設定の画面のぶん。やることの画面の 1 か所は残る）
  - `gmail_link.dart` に、先月からの取得・連携の確認（`ensureConnected`）・解析キャッシュを消す・診断 2 つを足した。
    `shift_image_reader.dart` に Gemini のモデル名。カレンダーのフック `CalendarSyncHook` に `lastError`（連携を ON にできなかった理由。
    以前は画面が `GoogleCalendarSync` かどうかを調べて読んでいた）
- 競合を選ばせる同期（`runDriveSync`）は選ぶダイアログを出すので `lib/widgets/drive_sync_dialog.dart` のまま。AppState を持たない画面のために
  `runDriveSyncFrom(context)` を足した（中身は同じ。Phase 6 で同期の仕組みへ）。Google アカウントの行・パスコード・Gemini のキーのシートも
  `lib/widgets` のまま（5-7 で端末の設定・同期の状態と一緒に移す）
- `ensureGoogleConnected`（`google_account_tile.dart`）は設定の画面だけが使っていたので、ViewModel の `ensureGoogle` に移して消した
  （判定は同じ: 今 API を叩けるか → 叩けなければ求める → ページを移動して連携する途中は失敗を知らせない）
- **直したこと**（どれも、以前は画面は壊れずに、できていないのにできたように見える形だった）:
  - 「ドライブの内容で置き換える」「この端末の内容で上書きする」: 失敗（error）以外をできたとしていたので、ドライブにまだバックアップが無い・
    連携が切れている・連携の復帰中でも「ドライブの内容にしました」「ドライブへ保存しました」と出ていた（何も変わっていない）→
    最新（upToDate）になったときだけできたとし、ほかは理由を出す（ホームの「ドライブから取り込み直す」は以前から upToDate で判定していた）
  - 同期（`runDriveSync`。設定・Google アカウントの行・ログインの画面・起動時・ホームの知らせから使う）でも同じ: 上げるときに連携が切れていた／
    復帰中でも「ドライブへ保存しました」「この端末の内容で上書きしました」と出し、同期できた（true）としていた → upToDate のときだけ。
    失敗は静かな同期（起動・ログインのあと）でも出す（この関数の決まり「エラーは必ず出す」に合わせた。競合で選んだあとの失敗も同じ）
  - ドライブ同期の ON/OFF・起動時のログイン: 端末に保存できないと（false も失敗）例外のまま画面に届かず、何も出なかった。さらに画面への
    知らせが飛ばされ、この起動の間は ON として動くのに画面は OFF のままだった → 理由を出し、画面はこの起動の間の値にそろえる
    （`AppState.setDriveSyncEnabled`・`setRequireGoogleLogin` は保存に失敗しても知らせる）。ON にしたのに保存できなかったときは、続けて同期しない
  - カレンダーへの自動連携: 連携を求めている間に取り込みが始まると、例外のまま画面に届かなかった → 理由を出す（何も変えない）
  - Gemini の行の説明: キーを変えてシートを閉じても、設定の画面が描き直されるまで前の説明のままだった → 閉じたら読み直す
  - アプリ内の Amazon の明細（診断）: 同じ日の並びが開くたびに変わりえた → 同じ日は ID の順
- 変えていないこと: 文言・並び・色・確認（置き換える・上書きするは必ず確認）・端末アプリ版だけの項目・残高不足チェックの金額の表記
  （0 以上の金額なので `yen()` でも以前の `¥${yenNum()}` と同じ文字）・ドライブの判定と保存の仕方（`DriveSync` は変えていない）
- テスト: `settings_test`（33。状態 4: 設定の写しと変更・行の説明（最終同期・自動バックアップ）・シフトの通知の言葉・Gemini の行。
  ドライブ同期の記録 1: 保存の失敗。ドライブの明示の操作 4: 置き換えの成功／ドライブに無い／連携切れ、上書きの成功と連携切れ
  （偽物のドライブの窓口で本物の `DriveSync` を動かす）。競合を選ばせる同期 3: 上げるときの連携切れ（ドライブに無いとき・「この端末を残す」）・
  「ドライブを残す」。Gmail・Google 3: 差分と全期間・連携の求め方・Amazon の明細の並びと件数。通知・カレンダー 5: 残高不足（−5,000 なら通知・
  85,000 なら「¥85,000」の見込みで通知しない）・通知の許可・自動連携の成功／失敗の理由／OFF・取り込み中。画面 13: 表示の切り替え・背景の印と変更・
  置き換え／上書きの確認とキャンセル・同期の状態・連携できないとき・保存できないとき同期しない・ON にしたら 1 回同期・Gemini のシートを閉じたら
  読み直す・メールの取得・自動連携したらシフトの通知を出す・残高不足チェック・Gemini の行・Amazon の明細）。
  既存の `screenshots/capture_test` は新しい import にした。カレンダーのフックの偽物 5 つに `lastError` を足した（期待値は変えていない）。
  変異: 置き換え／上書き／同期の上げる 2 か所の「最新のときだけ」・保存の失敗の言葉・保存に失敗しても知らせる・差分と全期間・同じ日の並び・
  60 件まで・残高不足の境目・取り込み中の例外・連携できなかった理由・ページ移動の途中・保存の失敗で止める（2 通り）・置き換え／上書きの確認・
  連携が要るの言葉・Gemini の読み直し・背景の印・背景の変更・シフトの通知の出し分け・リビジョンで読み直す・端末の設定の比べ方・ON にしたら同期・
  同期の本体の差し替え、の 26 か所のどれを外してもテストが落ちるのを確かめた
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,130 件成功・46 件スキップ（5-6b から +33）。`flutter analyze lib/ test/` は 105 件（lib 60 は 5-6b と同じ。
  +1 は新しいテストの material の import の info。移した画面の info は場所を変えただけ。warning・error 0）。`flutter build web --release` 成功（main.dart.js 6,439,446 バイト。5-6b から +12,928）。CI は 5-6b（2839333）成功

### 5-7 の進め方（2026-12-19 に決めた）
AppState の中身を `lib/app` の部品へ移し、AppState はそれを指すだけにする（5-7）。5-8 で本番のコードから AppState を外す。
⚠️ テストの 93 ファイルが AppState を直接使う（`payments`・`currentBalance`・`pendingDraws`・`saveData`・`exportJson`・`loadData` など）。
期待値を変えずに続けて使えるよう、5-8 ではテストの側に本番の部品（Store・Repository・計算・セッション）を組んだ入口を置き、型の名前を機械的に替える
（入口は別の名前にする。本番の AppState が残っているように見せない）。
| 段階 | 内容 |
|---|---|
| 5-7a | 端末ごとの設定（`DeviceSettingsStore`）・ドライブ同期の記録（`DriveSyncRecord`）を AppState から移す |
| 5-7b | 家計の部品をまとめる側（`lib/app/household_session.dart`）: Store・Repository・カレンダーへの書き出し・読込と自己修復・書き出しと取り込み・取り込みの鍵・保存のやり直し・自動バックアップ・外への処理を伴う設定（シフトの通知→予定の書き直し・残高不足の通知→予定の書き直し・自動バックアップ→その場で試す）。Provider はここから作る |
| 5-7c-1 | ドライブ同期・Gmail の取り込み・通知のサービスと `lib/app` の橋渡しをセッションへ |
| 5-7c-2 | 残りの部品（お知らせの帯・Google アカウントの行・同期のダイアログ・起動の門・取り込み中の覆い・同期の状態・カードのアイコン・ログインの画面）を Riverpod へ。`main.dart` の結線 |

### 5-7a の記録（端末ごとの設定・ドライブ同期の記録）
- `lib/app/device_settings.dart` に `DeviceSettingsStore`（`ChangeNotifier`）: 財布の現金・翌々月・背景・シフトの通知・残高不足の通知・
  自動バックアップ（と最後の時刻）を持ち、端末に保存する（`HouseholdStore.putDeviceValue` を渡す）。読み方・キー・既定値は以前の AppState と同じ。
  保存に失敗しても値は変えたまま知らせる（以前と同じ。失敗を画面に出していないのは既知の課題のまま）
- 新しい `lib/app/drive_sync_record.dart` の `DriveSyncRecord`: 同期するか・起動時のログイン・最後にそろえた時刻・そのときのドライブ側の時刻。
  保存できなければ例外（false も失敗）・値は変えたまま知らせる（5-6c で直した扱いのまま）。`saved_data_updated_at` は書かない（保存の列だけが書く）
- AppState はこの 2 つを作り、同じ名前の項目・メソッドはそこを指す（まだ移していない画面・テストのため）。変わったら AppState の見張りにも知らせる。
  読込（`_loadDataInner`）は 2 つの `load` を呼ぶ。`_saveDeviceSetting`・`_saveDriveSyncState` は消した
- Riverpod の側: `deviceSettingsStoreProvider`・`driveSyncRecordProvider`（今は AppState が作ったものを返す。5-7b でセッションから）。
  `deviceSettingsProvider`・`driveSyncSettingsProvider` は持ち主を見張って写す（AppState を見張らなくなった）。財布・翌々月・背景・ドライブの ON/OFF・
  起動時のログインは持ち主へ直接。シフトの通知・残高不足の通知・自動バックアップは変えたあとの外への処理があるので、5-7b まで AppState を通す
- ⚠️ `debugReplace`・`debugSet`（テストの準備）に `@visibleForTesting` を付けていない（AppState のテスト用の setter から呼ぶと解析が警告するため）。
  5-8 で AppState を外したら付ける
- **小さく変えたこと**: 自動バックアップの最後の時刻を、ファイルを書けた直後に残す（以前は古いファイルを消し終えてから。消すのに失敗すると、
  書けたのに時刻が残らなかった）。端末アプリ版だけの処理（Web は書き出さない）。⚠️ 自動バックアップの本体にはテストがまだ無い
  （`path_provider` を直接呼ぶため）。5-7b で置き場所を外から渡せるようにしてテストを足す
- テスト: 新しい `test/app/device_settings_store_test.dart`（11。端末の設定 6: 既定値・保存した値と範囲外の番号／空の時刻・キーと形・保存の失敗・
  再起動しても同じ・Riverpod が写す。ドライブ同期の記録 5: 読み方・4 つのキー・保存の失敗は例外で値は変えたまま・AppState の見張りにも知らせる・
  再起動しても同じと Riverpod が写す）。既存のテストの期待値は変えていない。
  変異: 既定値・番号の範囲・失敗しても知らせる・失敗を握る・保存の形（番号）・Riverpod の見張り・ドライブの失敗で知らせる・相手の時刻の保存／読込・
  AppState の読込 2 つ・シフトの通知で予定を書き直す・残高不足の通知で書き直す・AppState への知らせ 2 つ・カレンダーへ渡す通知の設定、の 16 か所の
  どれを外してもテストが落ちるのを確かめた（空の時刻の判定を外すのは同じ動き＝`DateTime.tryParse('')` は null なので数えない）
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,141 件成功・46 件スキップ（5-6c から +11）。`flutter analyze lib/ test/` は 105 件（5-6c と同じ。warning・error 0）。
  `flutter build web --release` 成功（main.dart.js 6,440,732 バイト。5-6c から +1,286）。CI は 5-6c（c0921ba）成功

### 5-7b の記録（家計の部品をまとめる側）
- 新しい `lib/app/household_session.dart` の `HouseholdSession`（`ChangeNotifier`）: Store・Repository 6 つ・端末の設定・ドライブ同期の記録・
  カレンダーへの書き出し・自動バックアップを作り、次の手順を持つ（AppState からそのまま移した。中身は変えていない）:
  起動時の読込（`load`。読込の途中で保存しない・直したもの／初回の書き込みは読み終えてから 1 回・一度きりの移行の済み印）、
  自己修復（`repairData`）、書き出し（`exportJson`）と全置換の取り込み（`importJson`。鍵・復旧点・保存の完了まで待つ・失敗したら戻す）、
  自動バックアップからの復元、取り込みの鍵（取る・外す・鍵を持ったまま処理する・取り込みが終わるまで待つ・`ensureEditable`）、
  保存（`saveData`。取り込み中の安全網）と保存のやり直し、ID の採番（`newId`・`newWorkplaceId`）、
  外への処理を伴う端末の設定（シフトの通知 → まだ始まっていないシフトの予定を書き直す・残高不足の通知 → 見込みの予定を書き直す・
  自動バックアップ → ON にしたらその場で試す）
- 新しい `lib/app/auto_backup.dart` の `AutoBackup`: 1 日 1 回・新しい 7 件を残す・取り込み中と保存が整っていない間は書かない（以前と同じ）。
  書く場所と「書ける端末か」を外から渡せるようにした（以前は `path_provider` を直接呼んでいてテストが無かった）
- AppState は `HouseholdSession` を作り（`session`）、同じ名前の項目・メソッドはそこを指すだけ。まとめる側の通知を AppState の見張りへ流す
  （まだ移していない画面のため）。テストが使う AppState の入口（`saveData`・`loadData`・`importJson`・`repairData`・テスト用の setter など）は残した
- Riverpod の側: `householdSessionProvider`（移行中は AppState が作ったもの）。時計・Store・Repository・カレンダーへの書き出し・
  端末の設定・ドライブ同期の記録・読み終えたか（`householdLoadedProvider`）はここから取る。端末の設定のうち外への処理を伴う 3 つは
  まとめる側を通す（5-7a までは AppState を通していた）。書き出し・取り込みの窓口は `SessionDataTransfer`（`AppStateDataTransfer` を置き換えた）
- `architecture_test`: 「保存する公開メソッドは取り込み中の変更を断る」は AppState と HouseholdSession の両方を見る。
  「saveData を呼ぶのは読込・取り込み・保存のやり直しだけ」は HouseholdSession の中を見る（AppState は同じ名前で呼ぶだけ、も確かめる）。
  `DateTime.now()` の許可は ID の採番ごと `household_session.dart` へ移した（数は同じ 1）
- ⚠️ `repairData`（テストからも呼ぶ）に `@visibleForTesting` を付けていない（AppState のテスト用の入口から呼ぶため）。5-8 で付ける
- テスト: 新しい `test/app/household_session_test.dart`（14。自動バックアップ 7: 書く場所・名前・中身・書いた時刻／7 件を残す（json 以外は数えない）／
  OFF・書けない端末・取り込み中・回復待ちでは書かない（書けない端末は一覧も出さない）／1 日 1 回／保存の成功で書き、初回起動の書き込みでは書かない／
  取り込みの成功のあと鍵を外してから取り込んだ中身で書く／ON にしたらその場で書き、一覧は新しい順で復元できる。部品の共有 6: Provider と AppState が
  同じ部品を返す／読み終えたかを写す／AppState の見張りに届く／Riverpod からシフトの通知・残高不足の通知・自動バックアップを変えても外への処理が走る。
  書き出し・取り込みの窓口 1: JSON・シフトの CSV（足す／置き換える）・自動バックアップの一覧と復元）。既存のテストの期待値は変えていない。
  変異: 書けない端末・OFF・書けない状態・書いた時刻・7 件・日付の比べ方・一覧の書けない端末・並び・json だけ・保存の成功で予約・
  取り込みのあとで予約・書ける状態の判定・ON にしたら試す・シフトの通知で書き直す・残高不足で書き直す・書く場所・端末の設定の共有・読み終えたかの見張り・
  Riverpod から 3 つの設定がまとめる側を通る・CSV の置き換え・復元・時計の共有、の 24 か所のどれを外してもテストが落ちるのを確かめた
  （`runIfDue` の「書ける状態か」は `run` がもう一度確かめるので、外しても同じ動き＝数えない）
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,155 件成功・46 件スキップ（5-7a から +14）。`flutter analyze lib/ test/` は 105 件（5-7a と同じ。warning・error 0）。
  `flutter build web --release` 成功（main.dart.js 6,442,921 バイト。5-7a から +2,189）。CI は 5-7a（b6f29b9）成功

### 5-7c-1 の記録（サービスと橋渡しをまとめる側へ）
- ドライブ同期（`lib/drive_sync.dart` の `check`・`diagnose`・`pushNow`・`pullNow`）・Gmail の取り込み（`syncGmail`）は、AppState の代わりに
  `HouseholdSession` を受け取る。中身（鍵・判定・作り直し・取りこぼしたら反映しない）は変えていない。読む先だけを替えた:
  変更時刻＝`store.state.dataUpdatedAt`、同期の記録＝`driveSyncRecord`、反映＝Repository（`cardRepository.reconcilePayments`・
  `balanceRepository.addDepositNotices`・`addPayPayTransfers`・`cardRepository.markGmailSynced`。AppState の同じ名前のメソッドは
  これを呼ぶだけだった）。端末名（`deviceLabel`）はまとめる側へ移した
- 通知の並べ直し（`NotificationService.rescheduleAll`）は家計データの正本（`HouseholdState`。読むだけ）を受け取る。やることは
  以前の `AppState.allTodos` と同じ締切の順で並べる（通知の番号の振り方をそろえる）
- `lib/app` の橋渡し: `SessionDriveLink`（`AppStateDriveLink` を置き換え）・`SessionGmailLink`（`AppStateGmailLink`）・
  `LocalDeviceNotifications`（`AppStateDeviceNotifications`。Store の正本を渡す）。どれも `householdSessionProvider` から作る
- まだ AppState を持つ画面（`main.dart`・ログイン・お知らせの帯・Google アカウントの行・同期の状態・Gmail の更新ボタン）は
  `appState.session` を渡す（5-7c-2 で Riverpod へ）
- テスト: サービスを呼ぶテスト 9 ファイルは、渡すものを `app.session` にした（機械的に置き換え。期待値は変えていない）。
  今まで結線を確かめていなかった所に足した: Gmail（入金のお知らせ・PayPay からの出金を足し、初回の取得済みにする）、
  ドライブ（判定が同期の記録を使う＝送ったあとは最新・ほかの端末が書いたら向こうが新しい・両方なら競合／同じ時刻に 2 回送っても
  ドライブ側の時刻は進む）。
  変異: 取得の期間の「今」・取得済みの印・入金のお知らせ・PayPay の出金・判定に渡すドライブ側の時刻・そろえた時刻・送る時刻
  （必ず進む時刻）・取り込みのあとの同期済みの記録、の 8 か所のどれを外してもテストが落ちるのを確かめた
  （このうち 5 か所は、変える前からテストが無かった）
- 検証: `flutter test` は UTC・Asia/Tokyo とも 1,158 件成功・46 件スキップ（5-7b から +3）。`flutter analyze lib/ test/` は 105 件（5-7b と同じ。warning・error 0）。
  Web のリリースビルドは、手元では作業を止めたため途中で終わった（成功・失敗を確かめていない）。PR の CI（`pr-check.yml` の `flutter build web`）で確かめる

### 5-7c-2 の記録（残りの部品と `main.dart` の結線を Riverpod へ）
- `main.dart` は AppState を作らず、`HouseholdSession` を 1 つ作って `householdSessionProvider` で渡す。provider パッケージは `lib` のどこも使わない
  （`architecture_test` に「lib は provider パッケージを使わず、AppState を import するのは `lib/app/providers.dart` の橋渡しだけ」を足した。
  パッケージと AppState そのものを外すのは 5-8）
- 新しい `lib/app/household_status.dart`: `storageStatusProvider`（保存の失敗・回復待ち）・`dataLockLabelProvider`（取り込み中の覆い）・
  `hasLocalDataProvider`（ログインの画面の逃げ道）。まとめる側の通知を写すだけで、同じ値なら画面を作り直さない
- 新しい `lib/app/gemini_settings.dart`: Gemini のキーとモデルの設定（`geminiSettingsProvider`）。状態にキーそのものは持たない（有無だけ）
- 移した部品: 起動の門・ログイン・取り込み中の覆い・お知らせの帯・Google アカウントの行・Gmail の更新ボタン・同期の状態・カードのアイコン・
  Gemini のシート。更新ボタンと同期の状態はまだ `syncGmail` を直接呼ぶ（Phase 6 の同期の仕組みで置き換える）
- 移すときに見つけて直したこと:
  1. 起動の門が、設定を読み終える前に「ログインを求めない」と判定することがあった（端末の読込が遅いと、連携済みでもログインの画面が出る）。
     読み終えてから判定する
  2. 根の画面の見張り（ドライブの自動保存・残高不足の書き直し）を外していなかった。画面ロックで作り直されると重なり、保存が二重に走りうる。消えるときに外す
  3. ログイン・連携の解除で、設定を端末に保存できないとぐるぐるのまま止まった。理由を出して操作に戻る
     （⚠️ この 2 か所は Google の許可が要るのでテストしていない。コードで確かめただけ）
- テスト: `test/app/shell_widgets_test.dart`（12 件）と `architecture_test` の 1 件。`home_screen_test` の 1 か所は、通知を出す先を
  まとめる側にした（期待値は同じ）。変異 8 か所（読み終えるのを待つ・見張りを外す・保存の状態・キーの保存し直し・端末のデータの有無・
  取り込みの確認・カードの画像・同期オフのときの帯）はどれも落ちるのを確かめた
- 検証: `flutter test` は UTC で 1,171 件成功・46 件スキップ（5-7c-1 から +13）。Asia/Tokyo は 1 回目に 1 件落ちた（下）。直してそのファイルは成功。
  `flutter analyze lib/ test/` は 106 件（+1 は新しいテストの material の import の info。warning・error 0）。
  Web のリリースビルド成功（main.dart.js 6,439,611 バイト。5-7b から −3,310）。実際の Chromium（390×844）で、起動 → 5 つのタブ → 再読込まで
  アプリの例外 0 件（この環境から Google へはつながらないので、連携・ドライブ同期の実際の通信は確かめていない）
- 落ちたテスト: `household_session_test` の「保存が成功したら…書く」。バックアップのファイルを書き終えるのを回数で待っていて、2 本同時に回して
  混んでいるときに間に合わなかった（アプリの不具合ではない）。書き終わる（JSON として読める）まで待つ形にした。期待値は同じで、
  自動バックアップの予約を外すと落ちることも確かめた

### 5-8 の記録（AppState と provider パッケージを外す）
- `lib/app_state.dart` を消し、`householdSessionProvider` は根で必ず渡すもの（渡さなければ例外）にした。`appStateProvider` は無くなった
- 外す前に、AppState の本文が転送だけかを機械的に確かめた。1 行の転送でなかったのは、コンストラクタのほかは「まだ含まれていない見込みだけを
  まとめて引く」「すべて確認済みにする」の 2 つ。どちらも本番の画面は `BalanceActions`（ViewModel）を使っていて、AppState の方はテストだけが
  呼ぶ写しだった → テストも `BalanceActions` を通すようにした（写しを試していた 3 件が、本番の処理を試すようになった）
- テストの入口は `test/support/household_harness.dart` の `HouseholdHarness`（以前の AppState の転送の部分）。86 のテストのファイルは、
  型の名前・import・渡し方だけを替えた。**期待値が変わっていないことは、置き換えを元に戻した文と比べて機械的に確かめた**
- `architecture_test` に足した: AppState・provider パッケージを戻さない／`HouseholdSession` を作るのは `main.dart` だけ／
  `HouseholdHarness` は転送だけ（本文の `{ }` を持つメンバーを固定）。AppState を見ていた規則は `HouseholdSession` だけを見る
- テストだけが呼ぶ入口（`repairData`・`debugReplace`・`debugSet`）に `@visibleForTesting` を付けた
- `pubspec.lock` から外したのは `provider` と、それだけが使っていた `nested` の 2 つ（ツールの再生成による版の変化は入れていない）
- 検証: UTC・日本時間の両方で全テスト 1,173 件成功・46 件スキップ（以前からの、画面の撮影用のテスト。`capture_test`）・失敗 0。`flutter analyze` は 106 件（すべて info。
  警告・エラー 0）。Web のリリースビルド成功（main.dart.js 6,439,424 バイト）。そのビルドを Chromium（390×844）で開き、起動・5 つのタブ・
  再読み込みでアプリの例外 0 件。足した規則 3 つは、わざと違反を入れて落ちるのを確かめた

### 5-8b の記録（残っていた端末の保存の例外を無くす）
- `KeyValueStore` を通していなかった 2 つ（画面ロック・Gemini の設定）を寄せた。キー・値の形は変えていない。
  SharedPreferences を直接 import するのは `key_value_store.dart` だけになった（`architecture_test` の許可リストも 1 つ）
- **不具合の修正（コードで確かめた）**: パスワードを変える途中で保存に失敗すると、新しいソルトと古いハッシュが端末に残り、
  次に開いたとき **前のパスワードでも新しいパスワードでも開けなくなった**。途中で失敗したら前の組へ戻し、使っている値は両方書けてから替える。
  解除・生体認証も、端末に書けてから替える（以前は false を見ておらず、解除できていないのに解除したように見え、次に開くと聞かれた）
- 失敗したら画面に出す: 画面ロックはお知らせ（前の設定のまま・スイッチも元の位置）、Gemini のシートは閉じずに理由を出す。
  Gemini は「端末に残っているか」を実際の値のまま出す（保存できていないのに保存済み、消せていないのにメモリだけ、と見せない）。
  元の例外は出さない（保存する値＝キーが文に入ることがある）
- テスト 6 件（ロック 5・Gemini 1）。前の組へ戻す所・消せない失敗を見る所・Gemini の保存済みの印 2 か所を壊すと落ちるのを確かめた
- 検証: UTC・日本時間の両方で全テスト 1,179 件成功・46 件スキップ（撮影用）・失敗 0。`flutter analyze` は 107 件（すべて info。増えた 1 件は
  テストの material の import で、ほかと同じ種類）。Web のリリースビルド成功（main.dart.js 6,443,318 バイト）。Chromium で起動・5 つのタブ・
  再読み込み＝アプリの例外 0 件（ブラウザの中で保存を失敗させる確認はしていない。偽物の保存先でのテストだけ）

### GPT 第 2 回レビューの対応（2026-12-23）
対象は `52b0fc7`。添付の再現テスト 6 件は、直す前に **6 件とも失敗** した（指摘どおり）。指摘はすべて採用。
テストの期待値は変えていない（`test/gpt_phase5_test.dart`。直したのは 2 行だけ: A2 は不変にしたことでコンパイルできなくなった書き込みを
`dynamic` 越しにして「書けない」ことを確かめる形に、S3 は時計を渡していなかった所に固定の時計を渡した＝`architecture_test` の決まり）。

| 指摘 | 直す前の結果 | いつから | 原因 |
|---|---|---|---|
| S1 不正なバックアップ | `{}` を取り込むと予定入金が 0 件に | 公開中の版から | 「JSON の表か」しか見ず、無い項目を「空」として読んでいた |
| S2 予定入金の二重加算 | 残高 +500 のはずが +1,000 | 公開中の版から | 受け取り済みの印は付けるが、付いているかを見ていなかった |
| S3 読込の失敗 | 失敗しても `isLoaded`・送信可になる | 公開中の版から | `finally` で必ず「読み終えた」にしていた |
| S4 保存のやり直しの変更時刻 | 再起動後の変更時刻が無い | 公開中の版から | 「時刻を発行しない」と「時刻を書かない」が 1 つの引数だった |
| A1 取引の途中の例外 | 途中の変更が残り、次の保存で書かれる | 移行で作った取引の不足（公開中の版は取引が無く、同じ事が起きうる） | 取引が正本を直接書き換えていた |
| A2 読み取りから正本を変えられる | 予定入金の額を 12,345 に書けた | 移行の判断（4-7）。公開中の版は全部書き換えられた | 包んだのはリストだけで、中のモデルは可変 |
| A3 Windows で検査が 15 件失敗 | （この環境では再現できない。区切りを `\` にした入力で確かめた） | 移行で足した検査 | `/` 区切りを前提に比べていた |
| 既知 1 給料の取り消し | 全部の月が外れる | 公開中の版から（最初の版） | 履歴に「どの月の給料か」が無かった |
| 既知 2 手入力の分割が 0% | 0% で登録 | 公開中の版から | 追加の画面が金利を渡していなかった |

「公開中の版から」は `58d564a` のコードを読んで確かめた（この版ではテストの入口が違うので、再現テストは流していない）。

**直し方**
- **S1**: `lib/domain/household/backup_format.dart`。形式の番号・書き出した日時・その版が必ず書いていた項目・全部の値の型を確かめ、
  新しい入れ物（`HouseholdState`）に読んでから差し替える。手動・復元・ドライブのどれも `HouseholdSession.importJson` の 1 か所を通る。
  断ったら何も変えない（鍵も取らない・同期済みにもしない）。理由に金額・名前は出さない。
  項目を足した順の表（git の履歴で確かめた）で、古い版のバックアップと「欠けたファイル」を区別する。
  ドライブに新しい形式があるときは、読まないだけでなく **上書きもしない**
- **S2**: 受け取り済みかの判定を、残高を変える取引の中へ入れた。入金・反映の 12 の操作を横断で見て、同じ種類の抜けが給料・入金通知・
  PayPay の出金・予定の受け取りなしにもあったので同じ形にした。戻り値で「処理しなかった」を返し、画面が理由を出す。
  印は予定・勤務先と月・通知の ID で見るので、同じ金額の別の入金は受け取れる
- **S3**: `StartupPhase`（読込中・正常・回復・失敗）。失敗の間は、編集・保存・ドライブへの送信・自動バックアップ・Gmail の反映・
  カレンダーの書き出しを、それぞれの入口で断る。読みかけの中身は見せない（読み終えてから正本に入れる）。
  `ready` は失敗でも終わる。専用の画面から、もう一度読む・診断・端末の保存をそのまま書き出す・バックアップから復元ができる。
  あわせて **端末の値の読み方を厳しくした**: 型の違う値・読めない日付は、以前は黙って捨て、次の保存で消していた。今は失敗にして元の値を残す
- **S4**: 変更時刻は、あれば必ず書く。新しく発行するのは編集のときだけ。起動時に「最後に変更した時刻」と「同期した時刻」を覚えて、
  時計が戻ってもそれより後の時刻を発行する
- **A1**: 取引は正本の写しに書き、本文が終わってから差し替える。例外なら写しを捨てる（データ・`revision`・通知・保存・変更時刻が
  そのまま）。入れ子の取引と非同期の本文は断る。途中で例外になる実際の経路: 無い分割・予定支出・ローンを編集／紐づけた（`firstWhere`）、
  やることを一覧から外したあとの書き換え、範囲外の行の削除、計算できない金利（NaN）の書き出し
- **A2**: 4-7 の判断を取り消し、モデルを不変にした（`final` と `copyWith`）。計算・画面が受け取るのは、全 49 項目の読み取り専用の見え方
  （`HouseholdData`。入れ子のリストも変更できない）。比べた案: 画面用の写しの型（DTO）は項目を二重に持ち、写し忘れが静かな間違いになる／
  読むたびの全部の写しは遅い／必要な所だけの写しは「必要な所」を人が覚える。不変なら写しは表の入れ物だけで済み、A1 と同じ仕組みを使える。
  4-7 で心配した「そのもの（`identical`）で比べる所」は ID で比べる形に直した
- **A3**: パスを `/` にそろえてから比べる。検査するファイルが 0 件なら失敗にする。PR の CI に Windows の job を足した（この検査と、
  ソースを読むテスト 2 つ）
- **既知 1**: 入出金の履歴に受け取った月（`paidSalaryKey`）を持たせ、その月だけ外す。以前の行は、金額と記録した日から月が 1 つに決まるときだけ
  外す。決まらなければ、どの月も外さずに画面で知らせる（推測で決めない）
- **既知 2**: 追加もカードの規則（カードの金利・Amazon の 2〜3 回は無料）で計算し、登録の前に見込みを出す。
  「手数料なし（金利0%）」を選べば 0%。カードの設定が 0% ならそのまま 0%。既にある 0% の分割は、正しい 0% と区別できないので直さない

**期待値を変えた既存のテスト**（どれも以前の動きが指摘された不具合だったもの。理由は各テストのコメント）
- `household_codec_test`: 変更時刻は、あれば必ず書く（S4）／`app_loading_test`: 壊れた JSON は「読み終えた」ではなく失敗（S3）
- `balance_repository_test`: 給料の取り消しは全部の月 → その月だけ（既知 1）
- `payment_tabs_test`: 手入力の分割の月額 12,000→12,600 円・3,000→3,450 円（既知 2。手計算はコメント）
- 「同じ入れ物が書き換わる」を確かめていた所 → 「同じ ID の行が置き換わり、元の値は変わらない」（A2）
- 計算の記録（`parity_hashes.json`・`forecast_snapshot.json`）は変えていない

**確かめたこと**
- 新しいテスト: `gpt_phase5_test`（6）・`backup_import_test`（17。以前の版が書いた架空データのバックアップ 6 つを含む）・`startup_phase_test`（22）・
  `double_receipt_test`・`save_retry_stamp_test`・`transaction_atomicity_test`・`read_only_view_test`・分割の金利（`installment_plan_test`）
- 守りを 1 つずつ外して、テストが落ちるかを見た（27 か所）。1 か所（同期した時刻を覚える処理）がすり抜けたので、
  テストを 1 件足して落ちるようにした
- 過去の 7 つの版で保存した端末のデータ（49 通り）が全部読める。8 つの版のバックアップ（54 個）が全部取り込める（どれも架空データ）
- 性能（明細 2,000 件・シフト 700 日・履歴 300 件、テストの実行環境・中央値）: 1 回の変更は 9.7〜10.1 → 10.1〜10.4 ms（財布の現金）、
  10.0〜10.2 → 10.2〜10.7 ms（明細の追加）。取り込み 294 → 226 ms。予想の計算（明細 2,000 件）は 1.0 秒で変わらない。
  時間のほとんどは保存する値を作る所で、写しの分は測定のぶれの範囲。ブラウザでの測定は Phase 9

- 全体の検証の結果は `docs/review-handoff.md` の「第 2 回・再レビュー」

**残るリスク**
- 項目が 1 つ増えるたびに `kBackupVersion` を上げ、`_laterKeys` と `_schema` に足す必要がある（忘れるとテストが落ちるようにした）。
  ⚠️ 公開中の版は番号を見ないので、公開中の版が新しい形式を読むのは防げない
- いちばん新しい項目（`cardIcons`）だけが欠けたバックアップは、1 つ前の版のものと区別できない。端末の保存でキーが丸ごと無いときも同じ
- ~~手動の復元は「この端末の編集」に数えない~~ → 再レビューの R1 で直した（下の節）
- 給料をボタンで受け取ったあとに同じ給料の入金通知が来たら、確認待ちに出る（同じお金かは断定できない）。勤務先を選んで受け取ろうとすると断り、
  「スキップ」を選んでもらう
- 取り消した給料の「実際の給料」の記録は残る（以前から）。以前の版の予定入金の行は、取り消しても受け取り済みの印を外せない
- 端末どうしの時計のずれ・複数タブの上書きは Phase 6

### GPT 再レビューの対応（R1〜R3、2026-12-23）
対象は `1e94db2`。添付のはずの `test/gpt_phase5_recheck_test.dart` は届いていなかったので、書かれていた手順から 5 件を組み立てた
（同じ名前で入れた）。直す前の `1e94db2` で **5 件とも失敗** し、値も指摘どおりだった。指摘はすべて採用。

| 指摘 | 直す前の結果 | いつから | 原因 |
|---|---|---|---|
| R1-1 手動復元のあと再起動すると同期済みに見える | `upToDate` | 公開中の版から | 取り込みはどれも変更時刻を新しくしなかった。`save_retry_stamp_test` がそれを正しい動きとして固定していた |
| R1-2 続けて別の端末が変えると復元した中身が消える | 9,000 円 → 2,000 円 | 公開中の版から | 上の続き。`remoteNewer`（取り込めばよい）と判定していた |
| R2 開いたままの画面の古い額で受け取れる | 500 円のはずの予定を、変更前の額で受け取れた（2 通り） | 公開中の版から | 取引の中で見ていたのは「処理済みか」だけで、「見た内容のままか」を見ていなかった |
| R3 不正な開始月 | `2027-13` の取り込みが成功し、開始月なし（＝全部の月に載る）になる | 開始月を足した版から（公開中の版を含む） | 「文字か」だけを見て、読むときに黙って null にしていた |

「公開中の版から」は `58d564a` のコードを読んで確かめた（再現テストは流していない）。

**R1: 手動の復元とドライブからの取り込みを分けた**
- 入口を 2 つにした。`HouseholdSession.importJson`（ファイル・貼り付け・自動バックアップ＝本人の操作）は、中身が変われば **この端末の変更** として
  新しい時刻を付ける。`importFromDrive`（ドライブ）は時刻を付けず、同期済みにする（取り込んだだけで送り返す無限の同期を防ぐ）
- 復元のあとドライブも変わっていれば、時刻の判定が「両方が変わった」になり競合として選ばせる。中身が同じ復元は変更に数えない
- 失敗したら、変更時刻・同期の記録・新しく増えたキーも元に戻す。保存のやり直しは元の時刻のまま書く
- 同期がオンなら復元した中身が自動でドライブへ送られる（ほかの端末にも届く）。確認画面に、ドライブへの影響を同期のオン・オフ別に出す
- 時刻だけに頼らない方法は Phase 6 で入れる（`docs/architecture-plan.md` §15 S3 の補足。最後に同期した中身のハッシュと比べる）。
  今回はやらない: 保存する記録の形が増え、版の系譜（S3）と一緒に決めないと 2 度変えることになる

**R2: 画面で見た内容を取引の中で確かめる**
- 決まりを 1 つにした: 入金・引き落としの操作は **画面で見ていた内容**（予定の額と日付・給料の勤務先と日付と見込み・引き落とし 1 件ぶん）を渡し、
  取引の中で今の内容と比べる。違えば何も変えずに false を返し、画面が「内容が変わった」と出す。開き直せば最新の額で処理できる
- 本人が打った実際の額は、見た額とは別の引数（`actual`）で渡す。画面が欄に入れておいただけの額（`prefilled`）は打った額とみなさない
- 横断で見た操作: 予定入金（受け取り・なし）、予定支出の払い済み、給料（受け取り・もう入っている）、引き落とし（引く・そのまま・まとめて 2 つ）、
  入金のお知らせ、PayPay の出金。変え方 16 通りとの組み合わせを表にして確かめた（`test/stale_screen_test.dart`）
- 正しい操作が通ること: 同じ額の別の入金、翌月の繰り返し、実際の額を打った受け取り、処理のあとの次の月
- 同じ種類でお金に効くものを 1 つ見つけて直した: **シフトの編集** は「その日の何番目か」で保存していて、開いている間に並びが変わると
  別のシフトを上書きした（給料の見込みが狂う）。開いたときの ID で探すようにし、もう無ければ理由を出す
- 直していないもの: 編集の画面が、開いている間に変わった同じ行を上書きする（Phase 6・8）。カレンダーのシフト・予定の削除は番目で消す
  （一覧は変更のたびに描き直されるので、古い番目が残るのは描き直しの直前に押したときだけ）。残高の入力中に取り込みで残高が変わる（Phase 6 で、
  入力の画面を開いている間は自動の取り込みを待たせる）

**R3: 年月と値の範囲**
- 年月の読み書きを `lib/domain/rules/date_keys.dart` に 1 つにした。`readMonthKey` は、項目が無い・null → null、正しい `yyyy-MM` → その月、
  それ以外（13 月・`2027-1`・空の文字・数）→ `FormatException`。Phase 7 の終了月もこれを使う
- 取り込みは断り、端末の保存から読めなければ失敗の段階にする（黙って null にすると、次の保存で元の値が消える）
- 型は正しいが値が不正なものを調べ、**以前の版が書けた値は断らない** ことを git の履歴で 1 つずつ確かめてから範囲を決めた

| 項目 | 受け付ける範囲 | 根拠 |
|---|---|---|
| 日付 | 実在する日時（2/30 は不可） | Dart は 2/30 を黙って 3/2 にする |
| 開始月・確定の請求月・受け取り済みの月・シフトなどのキー | `yyyy-MM`・`yyyy-MM-dd` の決まった形 | どの版も `DateFormat` で書いている |
| カードの引落日・締め日、勤務先の締め日・給料日、ローンの返済日 | 1〜31 | どの版も画面か保存で 1〜31 に収めている |
| 給料日の月のずれ | 0〜2 | 選択肢がこの 3 つだけ |
| ローンの回数 | 1〜1200 | 0 は割れない。上限は下の行と同じ |
| 分割の回数・残り | 0〜1200 | 以前の画面は 0・1 も登録できた。マイナスは計算が例外になり、大きすぎる値は計算が終わらない |
| 金額（整数） | ±2^53 まで | Web の数はこれより大きいと 1 円単位で狂う |
| 金利 | 有限で ±1,000,000 まで | 以前の画面は上限なしに打てた。NaN・無限大だけは書き出せなくなる |
| 割増の倍率 | 1 以上 | どの版も 1.0 が下限 |

- 断らないもの（正しい特殊値）: 定期支払いの引落日 0・45 など（以前の画面で打てた）、0 円・マイナスの額、項目の無い古い形
- 分割・ローンの画面も 1200 回までにした（`installmentCountProblem`）。画面で作れた値が、自分のバックアップで断られないようにするため。
  カードの引落日も、保存するときに締め日と同じく 1〜31 に収める

**期待値を変えた既存のテスト**（理由は各テストのコメント）
- `save_retry_stamp_test`・`import_atomic_test`・`backup_import_test`: 手動の取り込みは変更時刻が新しくなる（R1 の仕様変更）。ドライブからの
  取り込みは今までどおり時刻を付けないことを、別のテストで固定した
- `balance_repository_test`: 3,000 円の予定に 3,200 円を渡すと受け取れる → 断る（R2。3,200 円を実際の額として打ったときは受け取れる）
- `payment_tabs_view_model_test`・`card_payments_view_model_test`: 回数の上限（R3）。`card_days_backup_test`: 確認画面の文（R1）
- 呼び方が変わっただけ（期待値は同じ）: `double_receipt_test`・`balance_planned_view_model_test`・`due_items_test`・`home_notice_test`・
  `draw_reflection_test`。架空の ID を渡していた所は、本当に確認待ちに出る明細に替えた
- 計算の記録（`parity_hashes.json`・`forecast_snapshot.json`）は変えていない

**確かめたこと**
- 新しいテスト: `gpt_phase5_recheck_test`（5）・`manual_restore_sync_test`（19）・`stale_screen_test`・`domain/backup_values_test`（9）、シフトの編集 1 件
- 足した確認を 1 つずつ外して、テストが落ちるかを見た（44 か所）。43 か所でテストが落ち、1 か所はコンパイルが通らない（null の確認）。
  最初の回は 1 か所（読めなかった端末で空のバックアップを復元したときの時刻）がすり抜けたので、テストを足して落ちるようにした
- 過去の 7 つの版の本物の書き出し（架空データ、54 個）と固定のバックアップ 6 つが、厳しくした検査を全部通る

**この確認で見つけた、以前からの不具合（直していない。どちらも公開中の版にもある）**
- **給料日が休みで隣の月にずれると、次の給料が受け取れない**。受け取り済みの印が「ずれたあとの日付の月」なので、5/31（日）→ 6/1 の給料を
  受け取ると、6/30 の給料も受け取り済みになり、確認待ちにも予想にも出ない（手元で再現: 6/1 の 5,000 円を受け取ると、6 月ぶんの 6,000 円が
  予想から消えた）。月末払いで「翌営業日」、または月初払いで「前営業日」の勤務先だけで起きる。
  直すには印を「ずれる前の月」に変えるが、既にある印がどちらの月の意味かは記録から決められず、間違えると二重に受け取れてしまう。
  移し方を決めてから直す
- 勤務先を消してもシフトが残っていると、次の起動で同じ名前の勤務先が別の ID で作り直される（給料日の設定は初期値に戻る）

**残るリスク**
- 復元した中身と時刻の判定は、端末の時計のずれの影響を受ける（Phase 6 で中身のハッシュと版の系譜に替える）
- 端末アプリ（Web 以外）で 16 桁以上の金額を打つと、自分のバックアップが断られる
- シフトの CSV の取り込みは、2/30 のような日付をまだ 3/2 として読む

### GPT 再々レビューの対応（R4・R5、2026-12-23）
対象は `49ed57b`。R1〜R3 は合格。添付のはずの `test/gpt_49ed_test.dart` は届いていなかったので、書かれていた手順から組み立てた。

| 指摘 | 確かめた結果 | 今回したこと |
|---|---|---|
| R4 給料日が月をまたぐと、別の月の実給料を書き換え、次の給料が受け取り済みになる | 3 つとも再現。関係する別の現れ方も 4 つ見つけた | 設計（`docs/salary-month-design.md`）→ 本人の承認 → **実装した**（下の「R4 の実装」） |
| R5 登録できたローンがバックアップから戻せない | 再現（金利 1,000,001%）。同じ形の問題が金額・回数・倍率・シフト・分割にもあった | 直した（下） |
| 勤務先のアーカイブ | 今の削除は、未払いの給料と実給料を消し、次の起動で別の勤務先を作る | **提案だけ**（`docs/workplace-archive-proposal.md`） |
| Phase 6 で出る問題の報告 | 4 つ再現した（時計のずれ・Gmail の空の変更・勤務先の削除・2 つのタブ） | **報告だけ**（`docs/phase6-risks.md`・`test/known_risks_test.dart`） |

**R5: 値の範囲を 2 段にそろえた**
- 原因は R3 の自分の直し。以前の版が書けた値を、計算が終わらない・無限大になるという理由でバックアップの側だけ断っていた。
  端末には入っているので、その人は自分のバックアップを二度と戻せない
- 決まり: **① 画面が受け付ける範囲 ⊂ ② 保存・取り込みが受け付ける範囲**。① は `lib/domain/rules/value_limits.dart`、② は `backup_format.dart`

| 値 | ① 画面 | ② 保存・取り込み |
|---|---|---|
| 金額 | 0〜1 兆円未満（残高・財布は負も） | 整数なら全部 |
| 年利 | 0〜100% | 有限の数なら全部 |
| 割増の倍率 | 1〜10 | 1 以上の有限の数 |
| 分割・ローンの回数 | 2（ローンは 1）〜1,200 | 分割は整数なら全部、ローンは 1 以上 |
| 休憩 | 0〜1,440 分 | 整数なら全部 |
| 毎月の日 | 1〜31 | カード・勤務先・ローンは 1〜31、定期は整数なら全部 |

- 計算の側を、桁違いの値でも例外にならず必ず終わるように直した（円への丸め・深夜の分数・ローンの残債と完済の月・分割の残り回数）。
  ふつうの値では以前と同じ答えになることを、以前の計算と比べて確かめた
- 最後の守り: 保存すると戻せなくなる値は、Store の取引が断って何も残さない（`unrestorableAt`。バックアップの検査と同じ規則を使う）。
  以前から戻せない値がある端末では、関係のない編集を止めない
- 以前の版で入った範囲外の値は **そのまま**読め・書き出せ・取り込め・再起動できる。推測で直さない。編集の画面で開くと今の値が見え、
  範囲に直すまでその画面だけ保存できない
- 検査が保存のたびに走るので、日付の確認を速くした（明細 3,000 件で約 60 → 7 ミリ秒。6 万件の比較で答えは同じ）

**この確認で見つけて直した、以前からの不具合**
- 開いて保存しただけで金利が変わる（1.25% → 1.3%。ローンとカードの金利の欄が小数 1 桁に丸めていた）
- 「1,000,000」のように桁区切りを付けて打つと、ローンの元金・時給が黙って 0 円になる
- 読めない入力（「abc」「12%」）のカードの金利が、黙って 15% になる
- 桁違いの返済回数を打つと、ローンの見込みの表示が例外になる
- シフトの CSV の年が 5 桁以上だと取り込めてしまい、そのあとの自分のバックアップが戻せなくなる。その行だけ取り込まず「読めない行」に数える

**期待値を変えた既存のテスト**（理由は各テストのコメント）
- `domain/backup_values_test`: 桁違いの金額・回数・金利を「断る」から「受け付ける」へ（R5 そのもの）
- `card_rates_view_model_test`: 読めない年率は 15% にせず、理由を返す
- `payment_tabs_view_model_test`: ローンの返済日 40・0 は黙って 31・1 日にせず、カード・定期の画面と同じ理由を返す
- 計算の記録（`parity_hashes.json`・`forecast_snapshot.json`）は変えていない

### R4 の実装（給料の 3 つの日付を分ける、2026-12-23）
設計は `docs/salary-month-design.md`（承認された設計＝§1〜§9、実装で変えたところ＝§10）。

| 変えたこと | 場所 |
|---|---|
| 勤務月・支払月・入金日を 1 か所で作る。予想・確認待ち・カレンダー・入金の候補はすべてこれを使う | `lib/domain/income/paydays.dart` |
| 受け取りの記録を「勤務先 ID＋支払月」で持つ（`salaryReceipts`。書き出しの形式 2） | `lib/domain/models/salary_receipt.dart`・`backup_format.dart` |
| 以前の記録の移行と、公開中の版のための写し（`paidSalaryKeys`） | `lib/domain/income/salary_records.dart` |
| 受け取り・入っている・手動入金・お知らせに、本人が選んだ支払月を渡す。取り消しは実給料も受け取る前に戻す | `balance_repository_local.dart` |
| どの給料かを選ぶ画面、分からない記録と別の月に入った実給料の確認 | `balance_dialogs.dart`・`home_cards.dart` |
| Google カレンダー: 翌々月払いで、給料日がまだ来ていない分も書き出す（キーは同じ） | `calendar_export.dart` |

**確かめていて見つけて直したこと**
- 選ぶ札（Chip）の文字が白く、薄いピンクの上で読めなかった（以前から。`chipTheme` の文字に色を指定していなかった）。
  どの給料かを選べないので直した。**支払い・入出金の履歴などの札も読めるようになる**（見た目が変わる）
- 文字を大きくすると、入金のお知らせの勤務先の札が横にはみ出した（以前から）

**期待値を変えた既存のテスト**
- `stale_screen_test`: 開いている間に給料日の設定が変わったら、入金のお知らせの反映も断る（以前は受け取れた）
- `backup_import_test`・`household_codec_test` など: 形式 2・項目が 1 つ増えた数。`card_icon_test` は、以前の版のファイルを形式 1 として作る
- `balance_planned_view_model_test`: お知らせ・手動入金で、勤務先でなく給料（11/25 の給料（10 月分））を選ぶ
- `parity_hashes.json`: 給料日まわりの 1 項目（`xIncome`）だけ、120 件のうち 25 件を記録し直した。理由は設計 §10。予想・確認待ち・合計は変わらない
- `salary_pay_month_test` の 12 件: skip を外した。金額・日付の期待値は変えていない（操作の引数に、選んだ給料を足した。
  カレンダーの 1 件は見る範囲を前後 1 か月から 5 か月に広げた）

**残るリスク**
- 以前の記録のうち何件が「分からない」になるかは、本人の実際のデータで確かめていない（読まない方針のため）
- 公開中の版が動く端末と混ざっている間は、その端末で今の問題が起きる。形式 2 のファイルを公開中の版が取り込んでも、受け取り済みは保たれる
- 給料日の設定を後から変えていると、以前の記録の候補は今の設定から出す（設計 §9）

### 勤務先の退職済み（2026-12-23）
方式・決めたこと・見つけた二重計上は `docs/workplace-archive-proposal.md`（§5 が実装）。

| 変えたこと | 場所 |
|---|---|
| `Workplace.retiredOn`（退職済みにした日。無ければ勤務中）。書き出しの形式は 2 のまま（まだ公開していないので、R4 と同じ 1 回にまとめた） | `lib/domain/models/workplace.dart`・`backup_format.dart` |
| 退職済みにする・勤務中に戻す・完全に削除（関係するデータが無いときだけ）・切れたシフトをつなぐ | `shift_repository_local.dart`・`workplace_usage.dart` |
| 勤務先の ID を持つシフトからは、勤務先を作り直さない | `lib/domain/household/repair.dart` |
| 選択肢（シフト・繰り返し・履歴から・画像・CSV・入金）と、一覧・編集の画面・ホームの確認待ち | `lib/ui/features/workplaces` など |
| 勤務先が 1 つも無いときの給料も、残高を書いた日より後の分だけ予想に入れる（二重計上の修正） | `forecast_engine.dart` |

**期待値を変えた既存のテスト**（承認された仕様の変更。理由は各テストのコメント）
- `shift_repository_test`・`workplace_test`・`payday_calendar_test`: 「削除すると実給料・受け取りの記録も消える」→「関係するデータがあれば削除できない」
- `stale_screen_test`・`double_receipt_test`: 「開いている間に勤務先が消えた」は、削除ではなく取り込みで起こす
- 計算の記録（`parity_hashes.json`・`forecast_snapshot.json`）は変えていない

**気づいたこと（直していない）**: 「その他（手動入力）」のシフトは、次の起動で既定（25 日払い）の勤務先が作られてつながる。以前からの動きで、
金額は「前の月の合計を 25 日に」と同じになるが、起動の前後で一覧が変わる

## Phase 6 の記録（自動更新・同期）

順番は `docs/phase6-risks.md` §5: 6a タブの排他 → 6b ドライブの版の ID での判定 → 6c Gmail の空の変更をなくす → 6d 自動の処理。

### 6a 複数タブの排他（2026-12-23）
設計と、変えたところの理由は `docs/architecture-plan.md` §15 S2。

| 変えたこと | 場所 |
|---|---|
| 端末の保存に印（増える番号・タブ・変更時刻の控え）を付け、保存の直前に確かめる。違えば 1 つも書かない | `lib/data/stores/tab_coordinator.dart`・`persistence_engine.dart` |
| ほかのタブの書き込みを直接読む・Web Locks・storage イベント（端末アプリでは何もしない） | `lib/data/services/tab_storage*.dart` |
| 引き継がれたタブを止めて画面を覆う・「このタブで続ける」で読み直す | `household_session.dart`・`data_lock_overlay.dart` |
| 画面に戻ってきたときにも確かめる（止まっていたタブには知らせが届かないことがある） | `app_gate.dart` |

- テスト: `test/tabs_test.dart`（知らせが届かない・Web Locks が無い・保存の途中で落ちる・以前の版のタブが書く・3 つのタブの乱数の操作）と、
  `test/known_risks_test.dart` の P4（skip を外した）。偽のブラウザは `test/support/fake_browser.dart`
- 確かめたこと（2026-12-23）: 全テスト UTC・東京とも通る（1,560 件）。守りを 1 つずつ外した 25 通りのうち 24 通りでテストが落ちる
  （残る 1 つは、読み直している間に保存が頼まれたときの二重の守り。起こす経路が無いので残した）。Web のビルドを実際の Chromium の
  2 つのタブで開き、先のタブが止まる・「このタブで続ける」で入れ替わることを見た。**確かめていない**: Safari・実機
- `test/architecture_test.dart`: 読込の終わりの保存は `saveData` ではなく Store の `commit` を呼ぶ（鍵を持ったまま読み直すため）。検査もそれに合わせた

### 6b ドライブを版の ID・系譜・中身で判定する（2026-12-23）
設計と、変えたところの理由は `docs/architecture-plan.md` §15 S3・A7 の「実装で決めたこと」。

| 変えたこと | 場所 |
|---|---|
| どちらが変わったかを、版の ID・系譜（どの端末の何回目の保存まで見たか）・中身のハッシュで決める。時刻は表示だけ | `lib/drive_sync.dart`・`lib/domain/sync/drive_lineage.dart`・`lib/data/services/content_hash.dart` |
| 変わっていなければ中身を落とさない（一覧 1 回）。確認・保存・取り込みは 1 つずつ | 同上 |
| 書く直前にもう一度判定し、書いた後に、間に別の端末の保存が挟まっていないかを確かめる。挟まっていれば、その版を残して選んでもらう | 同上・`lib/data/services/google/drive_backup_file.dart` |
| 以前の版のアプリが保存し直して消えた項目（退職済みの日・履歴の印・受け取りの記録）を戻す | `lib/domain/household/newer_fields.dart`・`backup_format.dart`・`household_codec.dart` |
| 競合の画面に、違うところ（残高・件数）を出す | `lib/widgets/drive_sync_dialog.dart`・`lib/domain/household/household_diff.dart` |

- テスト: `test/drive_lineage_test.dart`（端末ごとに保存・時計を分け、割り込み・結果を受け取れない・再起動・2 つのファイル・以前の版の
  書き込みを起こす。3 台の乱数の操作で、選んでいない変更が消えないこと・同期が終わることを確かめる）、`test/domain/newer_fields_test.dart`。
  偽のドライブは `test/support/fake_drive.dart` 1 つにまとめた（4 つのテストに別々の偽物があった）。P1 の skip を外した
- 意味が変わって直したテスト: 認証の取り直しを待つ間の変更は、送る中身に入るようになった（以前は「未同期として残る」。どちらも失わない）。
  ドライブと同じ中身のファイルの復元は「そろっている」になる（以前は、同じ中身でも上げ直した）

#### 6b の独立レビュー（別の担当に、同じ設計書だけを渡して見てもらった。2026-12-23）
指摘 8 件のうち 8 件とも再現した。先に落ちるテストを足してから直した（`test/drive_lineage_test.dart`・`test/domain/newer_fields_test.dart`）。

| 指摘 | 直し方 |
|---|---|
| 端末に保存できていない変更もドライブへ送っていた。開き直すと変更は消えていて、「この端末が変わった」と判定し、古い中身で上書きする | 保存が終わるのを待ち、失敗していれば送らない |
| 送ってよいかの確認が、通信を待つ前だけだった。待つ間に別のタブが引き受ける・復元が始まると、古い中身・失敗する復元の中身を送る | 送る直前に確かめ直す。同期の記録は、このタブが引き受けているときだけ書ける（`putOwnedValue`） |
| 時計の遅れた端末の保存に、公開中の版の端末が気づかない（P1 が、版の混ざっている間だけ残っていた） | 更新時刻を、前に見た版より必ず後にする |
| 同じ月に給料が 2 回入る勤務先で、以前の版が間に書くと、別の端末で受け取った給料が未受け取りに見えることがあった（もう一度受け取ると二重に足される） | その月の給料日を全部説明できるときだけ戻す。できなければ本人に聞く |
| Google は「残す」にした過去の版の中身しか返さない（Google の説明で確認） | 先に「残す」にしてから読む。偽のドライブも同じ決まりにした。読めなくても同期は止めない |
| 上書きした版を選んで戻しても、ドライブには別の中身が残ったまま「最新です」と出た | 取り込んだ後すぐに書く（同期が OFF なら書かない） |
| 以前の版が間に書くと、何も変えていない端末にまで、どちらを残すかを聞いた | 求めるのは「前にそろえた版を見たか」だけにした（`DriveBase.mark`） |
| 「ドライブを残す」を選ぶまでの間の変更が、知らせずに消える | 変わっていたら、選び直してもらう |

- 直している間に自分で見つけたもの: 書いた後の確認が済まないうちに次の保存をすると、前の確認を忘れ、上書きした別の端末の版に
  気づけなかった。確認が済むまで、最初に元にした版から後を全部見直す
- 公開中の版の判定を写した端末（`OldDevice`）を混ぜた乱数のテストを足した（数を増やして 200 通りでも、選んでいない変更は消えない）。
  足した守りを外した 17 通りでテストが落ちる
- 残る制限: ① 公開中の版は、確かめずに上書きする（同時に書いたとき・見ていない版の上に書いたときは防げない）。② 以前の版が間に書くと、
  退職済みの取り消しが戻ることがある（金額には関係しない）

### 6c Gmail に変化がなければ保存しない（2026-12-23）
起動と更新のたびに、何も変わっていなくても明細の ID を振り直して保存し、「この端末での変更」になっていた（`docs/phase6-risks.md` P2）。
5 分ごとに取得すると、触っていない端末どうしが毎回競合する。

| 変えたこと | 場所 |
|---|---|
| 同じメール（無ければ同じ内容）の明細は、ID と並び順を引き継ぐ | `lib/domain/gmail/reconcile.dart` |
| 同じ内容のメールが 2 通あるときは、前に取り込んだ方を選び続ける（後から届いた方に替わると、手書きのメモ・付け替えが外れる） | 同上 |
| 作り直した中身が前と同じなら、保存・変更時刻・画面の作り直しをしない（`transact(skipIfSame: true)`） | `lib/data/stores/household_store.dart`・`card_repository_local.dart` |

- 比べるのは保存する値の全項目（項目を足しても漏れない）。使うのは自動の作り直しだけで、本人の操作では使わない
- テスト: `test/gmail_no_change_test.dart`（同じ取得を繰り返す・金額が直る・2 通のメール・乱数で何度も取り込む）と P2（skip を外した）。
  守りを外した 10 通りのうち 10 通りでテストが落ちる
- 期待値を変えたテスト: `test/data/card_repository_test.dart` の 2 か所（ID を振り直して必ず保存する、という以前の動きを固定していた）

### 6d 自動の更新・同期を 1 か所から動かす（2026-12-23）
設計は `docs/architecture-plan.md` §6・§7・§15 A8 と、その「実装で決めたこと」。

| 変えたこと | 場所 |
|---|---|
| きっかけ（起動・復帰・定期・データの変更・通信の復旧・入力の終わり・日付の変わり・Google の連携の更新）を 1 か所で受け、Gmail 5 分・ドライブ 2 分・変更の 15 秒後に動かす。失敗は 1 分から倍にして最大 30 分 | `lib/app/sync/sync_coordinator.dart` |
| ドライブ・Gmail の部品を `lib/app/sync/` へ。`DriveSync.instance` は無くし、Provider が 1 つ作る | `drive_sync.dart`・`gmail_sync.dart`・`sync_providers.dart` |
| 入力・確認の画面を開いている間は、ドライブの内容を取り込まない（送るのは続ける）。開いているものは全部「途中」とみなし、見るだけの画面だけが `viewRoute` で名乗る | `editing_session.dart`・`lib/widgets/editing_route_observer.dart`・`lib/ui/core/routes.dart` |
| 編集している間に別のタブで同じものが変わったら、保存の前に聞く。消えていたら保存しない（10 種類の編集画面） | `lib/widgets/edit_check.dart` |
| 更新ボタンを外し、状態の印と 1 行（ホーム）・詳細（端末・メール・ドライブ別）にした。手動の更新・再試行・診断は設定に残した | `lib/ui/features/sync/` |
| 画面ロックを Navigator の上に置いた。ロックの間は見えていないのと同じ扱い | `lib/widgets/lock_gate.dart`・`lib/lock_service.dart` |
| Google との通信に 30 秒の制限時間 | `lib/data/services/google/timeout_client.dart` |
| カレンダーのシフト・予定の編集と削除を「何番目か」ではなく ID で | `calendar_view_model.dart`・`shift_form_view_model.dart` |

作っている間に見つけて直した不具合:
- 履歴などの画面やダイアログを開いたまま離れると、戻ってロックが掛かっても、開いていた画面が見えて操作もできた（公開中の版にもある）
- 1 分以上使っていると、別のウィンドウを一瞬見ただけでパスワードを聞かれた（離れていた時間ではなく、解除してからの時間で見ていた）
- 通信が返ってこないと、同期がそのまま止まって、読み直すまで動かなかった（制限時間が無かった）
- メールの取得が長引くと、その間ドライブの確認も止まった（この段階で作った段取りの中。テストで見つけた）
- 設定・メールの画面で Google の連携を更新しても、止まっていた自動の確認は次に画面へ戻るまで再開しなかった（同上）
- 「利用先を編集」「分割に変換」を閉じるとき、入力欄を先に片付けていて、開発版で例外が出ていた

テスト: `test/app/sync_coordinator_test.dart`（時間を進めて、間隔・再試行・隠れた・切れた・別のタブ・入力の途中・競合・ページの移動・
カレンダー）、`test/app/sync_screens_test.dart`（表示・画面のきっかけ・入力の途中の見分け・画面ロック）、`test/edit_check_test.dart`
（10 種類の編集画面 × 変わった・消えた・自動の記録だけ）、`test/data/timeout_client_test.dart`。
確かめたこと（2026-12-23）: 全テスト UTC・東京とも 1,712 件が通る。守りを外した 37 通りのうち、はじめは 6 通りでテストが落ちず
（確認の途中で隠れたとき・競合の時刻など）、確かめる内容を足して 37 通りとも落ちるようにした。Web のビルドを Chromium で開いた。
**確かめていない**: 本物の Google との通信・実機・Safari

### 6d の独立レビュー（2026-12-23）
実装を知らないレビュー役（サブエージェント）に、写しの上で壊し方を探してもらった。金額の誤り・二重計上は見つからなかった。
見つかったものは全部、自分のテストで先に再現してから直した。

| 見つかったこと | 直し方 |
|---|---|
| **止まっていたタブに戻っただけで、保存できていない変更が黙って消えた**（自動で読み直していた） | 保存できていない変更があるか（`HouseholdStore.hasUnsaved`）を見て、あれば自動では読み直さない。覆いに「続けると消える」と出す |
| 覆いの「このタブで続ける」を押した後、自動の確認が動き出さないことがあった | 自動で動ける状態に戻ったら、次の確認の予定を掛け直す |
| つながっていないとき・保存できていない変更があるときに、連携の更新で Google のページへ移動した（ブラウザの「接続できません」になる・変更が消える） | 移動してよいかの判断に両方を足した。保存の途中なら終わるのを待つ |
| ドライブへ送ったあとの重なりの確認ができていないのに「最新」と出た（設計 §15 S3 の 4 と違う） | 「送りました（確認待ち）」にし、次の確認で確かめる |
| 通信に失敗したときも、消したことにしたカレンダーの予定の ID を忘れた（「足りない見込み」の予定がずっと残る。以前からの不具合） | 消えた・もう無い（404・410）と分かったものだけ忘れる。つながっていない間は見直しを待つ |
| 失敗した後に時計が巻き戻ると、再試行が何日も止まった | 最長の待ち時間より先の予定は、時計が動いたとみなしてすぐ試す |
| 前の通信の失敗が残っていて「入力が終わったら取り込みます」が出なかった | 確認できた時点で、前の失敗を消す |

同じ見直しで足したもの: 値を 1 つ書き直すダイアログ（残高・財布・予算・金利・実給料）も、開いている間に変わっていたら聞く（`EditCheck.value`）／
Google の復帰が返ってこなければ 1 分であきらめる／Google のページから「戻る」で戻ったら同期を続ける／ドライブへの保存は大きさに応じて長く待つ。
守りを外した 25 通りのうち、はじめは 4 通りでテストが落ちず、確かめる内容を足した。その途中で、「保存が終わった」合図が
「保存済み」の印より先に届く穴も見つけて直した（印を保存の列の中で付ける）。

## Phase 7 の記録
### 7a 定期支払いの終了月（2026-12-23）
- `Subscription.endMonth`＝最後の利用月（その月は含む。null は続いている）。判定は `isUsedIn` 1 か所なので、支出・予想・確認待ちが同じになる。
  カード払いは翌月に落ちるので、終わった月の翌月にも 1 回落ちる
- 終わったものは消さず、一覧の最後に「終了」で残す（Q12）。月の合計・ホームの案内には入れない
- 書き出しの形式を 3 に上げた（`reserveAmount`＝確保しておきたい金額も同時に足した。画面は 7b）。公開中の版で保存し直すと終了月は消えるので、
  ドライブから取り込むときにこの端末の値を残す（`kRowFieldsAddedIn`）
- テスト: `test/subscription_end_month_test.dart`。以前の版のまねは `test/support/old_app.dart` の 1 か所にまとめた

### 7b 自由に使える金額・確保しておきたい金額（2026-12-23）
- 式は `freeToSpend`（`lib/domain/forecast/forecast.dart`）1 か所: 今日から翌々月末までの、いちばん少ない残高 − 確保額。0 より小さければ 0 円にして、
  足りない額を別に出す。財布の現金は入れない。確かでない入金（確定していないもの全部。画面で「見込み」と出る行）を除いた額も根拠に出す
- **規則を変えた**（設計 §15 A5）: 同じ日は**出金が先、入金が後**。以前は同じ日を相殺していた。いちばん少なくなる日・足りない日・
  カレンダーの残高不足の通知に効く（月末の見込みは変わらない）。例: 残高 8,000円・同じ日に引き落とし 10,000円と給料 5,000円 →
  以前は「足りている（3,000円）」、いまは「2,000円足りない」。以前の規則を確かめていたテスト 1 件は、新しい規則の期待値に書き換えた
- 残高の入力から 14 日以上・未入力・「要確認」の引き落とし・保存できていない・ドライブの競合のときは「参考」と出し、数字を目立たせない
- 最低残高までの内訳は、その日の入金を入れない（起点に全部足すと、最低残高になる）
- テスト: `test/free_to_spend_test.dart`（手計算と、乱数 500 通りで「使い切っても確保額を割らない」）・`test/ui/features/free_to_spend_card_test.dart`

### 7b-2 見込みが多く・少なく出ていた 3 つの不具合（2026-12-23。どれも公開中の版にある）
自由に使える金額を作っていて見つけ、テストで再現してから直した。
1. **確認待ちの引き落としが、月が変わった瞬間に予想から消えた**。残高からも引かれていないので、その分だけ見込みが多く出る（先月の入金も同じで、
   こちらは少なく出る）。→ 残高を書いた日より後でまだ処理していないものは、今月の行として残す（残高を書いた月まで戻る。長くて 1 年）。
   残高を一度も書いていなければ、以前のとおり先月より前は入れない
2. **カードの引き落としを「残高に入っている」と確かめても、予想でもう一度引いていた**（二重。ローン・定期・予定支出は外れていた）。
   → 処理済みの記録を見て外す。銀行の確定が何通かに分かれていれば、確かめた分の額だけ外す。その請求の中のカード払いの定期も一緒に外す
3. **カード払いの定期が、確認待ちのカードの額に入っていなかった**（予想では別の行で引いている）。「引く」と、定期の分が残高からも予想からも消える。
   → その請求の定期を足す。明細が無く定期だけのカードも確認待ちに出す。銀行の確定が来ていれば確定額に含まれるので足さない。
   設計の決定（確認待ちの日付・金額を予想と同じ規則にする＝2026-11 の Q3）に実装が合っていなかった。
   乱数の家計データ 120 件で、同じデータなら変わるのはカードの確認待ちの額だけ（予想は変わらない）と確かめた。
   カレンダーのカードの額は、定期を出さない決まりなので変えていない（確認待ちの額と、定期の分だけ違う。Phase 8 で、詳細に
   「このカードで払う定期 ¥◯◯ も同じ日に落ちます（カレンダーには出していません）」と書くようにした）

確かめ方: 「データが同じなら、日付が進むだけでは月末の見込みは変わらない」を、手計算と乱数の家計データ 40 件（70 日分）で確かめる
（`test/forecast_month_turn_test.dart`）。固定データの記録では、10/30 に見た 12 月末の見込み 52,010円が、直す前は 12/20 に見ると 62,380円、
直した後は 52,010円のまま。1 月末は、直す前は 12/20 に見ると 48,610円・1/5 に見ると 134,480円、直した後はどちらも 38,240円。
残ること: 開始日の無い以前の分割払いは、何回目か分からないので「今月だけ」に数える（見る月で変わる。推測で決めない）

### 7c 見込みが変わった理由（2026-12-23）
- 計算は `lib/domain/forecast/forecast_change.dart`（純粋な計算）。予想の行に「同じ動きと分かるキー」を付け、いまの記録（`ForecastEngine.record`）と
  前回の記録を月ごとに比べる。月末＝起点＋行の合計なので、**理由の合計は必ず月末の差と一致する**（乱数の家計データどうしでも確かめる）
- 日付を過ぎて反映した行（引いた・受け取った・残高を書き直した）は、起点の差と打ち消す。残った分だけを「残高の修正・予想に無かった出入り」にする。
  予定どおりに落ちた・入っただけなら理由は出ない
- カードの請求は、同じ請求のカード払いの定期と合わせて 1 つとして比べる（銀行の確定で定期の行が消えても「定期がなくなった」と出さない）。
  中身と額が合うときだけ店の名前で出し、合わないときは請求 1 件の変更として出す（説明を作らない）
- カードの名前をまとめただけでは理由にしない（前回の記録の名前を、いまのまとめ先で読み替える）
- 比べる記録（`lib/app/forecast_baseline.dart`。端末ごとの `local_forecast_baseline`）を取り直すのは、①本人が「確認した」を押した
  ②まだ無い・読めない・古くてどの月も比べられない ③本人がバックアップから復元した、のときだけ。ドライブの自動の同期では取り直さない（Q2）。
  「確認した」は **画面で見ていた見込み** を記録する（押すまでに変わった分は、次の理由に出る）。書けなければ記録を変えずに知らせる
- 画面: ホームの「月末の見込み」のカードに、月末の額が変わったときだけ 1 行出し、押すと月ごとの理由の一覧
- テスト: `test/forecast_change_test.dart`（手計算と、乱数の家計データどうしで「理由の合計＝差」）・`test/app/forecast_baseline_test.dart`・
  `test/ui/features/forecast_change_card_test.dart`。計算・記録・画面の 24 か所をわざと壊し、全部テストが落ちることを確かめた

## 次の作業
いまの作業と再開の手順は `docs/resume.md`。

### 7d 元に戻す（2026-12-23）
- 画面でした操作のあと、画面の下に「◯◯を削除しました　元に戻す」を 8 秒出す（`lib/widgets/notice_host.dart`）。押すと、その操作で
  変えた所だけを戻す。対象は設計 §9.4・§15 A3 と本人の決定 Q10 のとおり: 明細・予定支出・予定入金・分割・定期・ローン・引き出し・
  シフト（変える・消す・まとめて足す）・予定・やること・残高と財布の書き直し・確認待ち・入金・給料の受け取り
- **仕組み（採用した案）**: 操作ごとに「逆の操作」を書かず、操作の前と後の家計データの差を、いまのデータに逆向きに当てる
  （`lib/domain/household/household_change.dart`）。比べた案:
  - A 操作ごとの逆の操作（以前の「画像から登録したシフトを取り消す」がこの形）: 一緒に変わるもの（削除の墓石・払い済みの印・処理済みの ID・
    残高・基準日・履歴）を 1 つでも戻し忘れると、戻した明細が次の取り込みで消える・予想で二重に引く、になる。操作は 30 以上ある
  - B 前の状態へ丸ごと戻す: 簡単だが、そのあとに自動で取り込まれた明細などが黙って消える
  - **C 差を逆向きに当てる**: 漏れない。関係ない変更は残る。変えた所がそのあとで変わっていれば、全部やめて理由を出せる
- 戻さないとき（何も変えずに「元に戻していません。そのあとで内容が変わっています」）: 変えた所がそのあとで変わった・取り込みや復元があった・
  シフトなどの勤務先が無くなった・カード名がまとめられた・もう戻した。残高だけ・印だけを戻すと二重に引くので、途中までは戻さない
- 元に戻すのも新しい変更として、同じ保存の列・同期を通る（変更時刻は戻さない）。覚えるのは最後の 1 回だけで、端末には保存しない
- 帯は SnackBar にしない: 下から出るシートの後ろに隠れて押せない。`MaterialApp.builder`（画面ロック・取り込み中の覆いの内側）に置く。
  読み上げを使っているときは時間で消さない
- カレンダー: 消したシフト・予定を戻すときは、カレンダーから消えたのを確かめてから新しい予定として作り直す。消せていなければ
  残っている予定を書き直す（確かめずに作り直すと 2 つになり、確かめずに書き直すと出てこない）。
  ⚠️ 実際の Google カレンダーでは確かめていない（この環境からつながらない）
- 確認の画面を減らした（Q10）: 明細 1 件の削除。すぐ元に戻せて、ゴミ箱にも残る。金額の変更・確認待ちの引き落とし・まとめて削除・
  外へ影響するものの確認は残した。取り込み・復元・ゴミ箱を空にする・カードをまとめる・勤務先の削除には「元に戻す」を付けない
- 画像からの登録の専用の取り消し（`undoShiftsBatch`・`removeAddedShifts`・`sameExceptCalendar`）は、同じ仕組みに置き換えて消した
- テスト: `test/undo_operations_test.dart`（操作 40 通りで、元に戻すと保存する全項目・予想の行・確認待ちが前と同じ／開き直しても同じ／2 回押しても
  変わらない、戻さない条件、カレンダー）、`test/domain/household_change_test.dart`（`HouseholdState` に項目を足して戻し方を足し忘れると落ちる・
  乱数のデータ）、`test/widgets/notice_host_test.dart`（シートの上から押せる・時間・狭い画面と大きい文字）。変異 26 か所はすべて落ちるのを確かめた

### 7e の途中で見つけて直した不具合: 分割の初回の月（2026-12-23）
- **起きていたこと**: 締め日が月末以外のカード（例: 15 日締め・翌月 10 日払い）で、締め日を過ぎてから使った（12/18）買い物は、一括なら 2/10 に
  正しく入るのに、分割にすると初回が 1/10 に入っていた。最後の回も 1 か月早く終わる。明細を分割に変えると、引き落としが 1 か月早まって見えた。
  カード払いの頭金も同じ。試算（7e）で一括と分割を並べて見つけた
- **原因**: 締め期間で集計するカードの請求に足す分割・頭金を、利用した暦の月の翌月に決め打ちしていた（`cardFoldedExtrasOf`）
- **直し方**: 使った日が入る請求の月を `BillingRules.payMonthOf` の 1 か所で決め、請求の額・内訳・「うち分割」・残りの回数・確認待ちが同じものを使う。
  利用月の支出（①。グラフ・年間）は暦の月のまま変えない。ローンの月々は月で登録する（日が無い）ので変えない
- **影響**: 締め日を月末以外にしたカードの、締め日を過ぎた日の分割・頭金だけ。月末締め（既定）のカードの数字は 1 円も変わらない。
  保存しているデータは変えない（計算だけ）。乱数の同じ家計データ 120 件で新旧を比べ、変わったのは該当するカードのある 10 件のそのカードだけ、
  利用月の支出は 120 件とも同じことを確かめた（`parity_hashes.json` を記録し直した）
- テスト: `test/installment_closing_test.dart`（7 件。期待値は手計算。直す前は 5 件が落ちる）

### 7e 支出シミュレーション（2026-12-23）
- ホームの「自由に使える金額」から「買ったらどうなるか試す」。金額・使う日（今日〜翌々月末）・払い方（カード／口座からすぐ／現金）・カード・
  支払い回数・手数料なしを入れると、口座から出る日と額、今月末・来月末・翌々月末の前と後、いちばん少ない残高、自由に使える金額、足りなくなる日を出す
- **試算だけの式を書かない**（`lib/domain/simulation/spending_simulation.dart`）: いまの家計データに支払いを 1 つ足した見え方を作り、同じ
  `HouseholdCalc` に渡す。締め日・休日・分割の金利・確定した請求の扱いが、本当に登録したときと必ず同じになる。登録との一致は乱数のデータで確かめた
- **どこにも書けない**: ViewModel が Repository を持たない。家計データ・変更の番号・端末の保存・中身のハッシュが変わらないことをテストで固定した
- 言い切らないところ: 引き落とされる月の請求がもう銀行で確定していると、予想は確定額を使うので、この支払いは入らない → 「足りる」と言わず、
  見込みに入っていないと出す。残高が古い・保存や同期の問題があるときは、ホームと同じ理由（`freeToSpendProvider`）を並べて参考にする
- 今日の口座払いは、予定支出ではなく残高を減らして計算する（残高を今日書いていると、今日の予定は「もう残高に入っている」として予想から外れるため）
- 財布の現金を設定で隠しているときは、記録していない額と比べない
- 1 回の試算の時間（この環境の Dart VM）: 明細 1,000 件で約 25ms、3,000 件で約 55ms。予想を何度も作り直しているので Phase 9 で見る
- テスト: `test/domain/spending_simulation_test.dart`・`test/ui/features/spending_simulation_screen_test.dart`（幅 320・文字 2 倍を含む）。変異 24 か所で確かめ、見逃した 1 か所（過ぎた日を選んだままのとき）はテストを足した

### 7f ホームの並びと表示（2026-12-23）
- 項目ごとに「いつも出す」「『詳しく見る』に入れる」「出さない」と並びを選べる（ホームのいちばん下・設定の「表示・通知」から）。つまみで動かすか、
  目の印のメニューで置き場所を変える。初期に戻せる。「詳しく見る」をはじめから開いておくこともできる（Q7）
- **端末ごと**（Q4）: `local_home_layout`（`lib/app/home_layout.dart`・`DeviceSettings.homeLayout`）。書き出し・ドライブ同期・変更時刻には触れない。
  保存した形に無い項目（新しい版で増えたもの）は、既定で 1 つ前にある項目の後ろに出す。読めない値は既定の並び（見た目だけなので起動を止めない）
- 既定: 残高 → 月末の見込み → 自由に使える金額 → 確認待ち → 次の引き落とし → 操作 → 予定 → 月ごとの収入・支出。
  収支の内訳・扶養の壁・目標・固定費・年間サマリーは「詳しく見る」にたたむ（Q7）
- **隠せないもの**: 保存の失敗・同期の競合と連携切れ・引き落としに足りない日は、並びに関わらずいちばん上。確認待ちを隠したときも、答えないと見込みが
  正しくならないもの（請求の月が決まらない確定・勤務先の無いシフトなど＝`HomeNoticeKind.changesForecast`）は上に出す。予算オーバーはたたまない。
  たたんでいる扶養の壁が近い・超えているときは「詳しく見る」に 1 行出す
- たたんだ項目は作らない（年間サマリーなどの計算もしない）。そのために目安の Provider を項目ごとに分けた
- テスト: `test/app/home_layout_test.dart`・`test/ui/features/home_layout_screen_test.dart`

### 7g 動作の記録（2026-12-23。`lib/app/event_log.dart`）
- 「いつの間にか同期が止まっていた」を後から調べるため、起動・この端末への保存の失敗と復旧・復元・メールの確認・ドライブの確認／保存／取り込みの
  **種類・結果・時刻・件数・回数だけ** を端末に残す（`local_event_log`。300 件・30 日まで）。設定のいちばん下と「同期の状態」のシートから見る・コピー・消す。
  読込の失敗の画面の診断にも、新しい 20 件を出す
- ⚠️ 金額・名前・メールの中身・エラーの文は入れない。`EventLog.add` は決まった種類と数だけを受け取り、文字を渡す口が無い
- 同じ日の同じ結果は 1 行にまとめる（2 分おきの確認で、失敗が流れないように）。件数のあるもの（メールで明細が 3 件増えた など）はまとめない
- 家計データではないので、書き出し・ドライブ・変更時刻・画面の再計算には関わらない。書けなくても何も止めない。別のタブが引き受けた後は書かない
- 読込の失敗のときも記録だけは書く（読めなかった家計データには触らない＝`startup_phase_test` は記録以外の全キーが変わらないことを見る）

### 7h バックアップの案内（2026-12-23。`BackupHintCard`）
- ドライブと同期していない人にだけ、ホームのいちばん下に 1 つ出す: 「ドライブと同期する」「ファイルに書き出す」「あとで」。
  入力が 10 件貯まるまでは出さない（使い始めの人に出さない）
- 「あとで」・ファイルに書き出せたら 30 日出さない（端末ごと＝`local_backup_hint_hidden_until`）。共有の画面で取り消した・書けなかったときは、
  控えができたことにしない（`exportTextToFile` が渡せたかを返す）

### CI の遅い機械で時間切れになったテスト（2026-12-23）
- 70b3798 の CI で、乱数の家計データ 40 件を 1 本で見るテスト 2 本が 30 秒の制限を超えた（計算の誤りではない）。5 件ずつ 8 本に分けた（見る範囲は同じ）

### 7 の独立レビュー（2026-12-24）
別の担当に、設計書と 7a〜7h の差分だけを渡して見てもらった。6 件とも、再現するテスト（`test/forecast_pending_gaps_test.dart`。
期待値は手計算）が修正前に落ちることを確かめてから直した。2〜6 は公開中の版にもある。

| # | 起きていたこと | 直し方 |
|---|---|---|
| 1 | 試算: 口座からすぐ払って残高がマイナスになっても、このあと引き落としが無ければ「足りる」と出た | `firstShortage`（いまの残高がもう足りなければ今日） |
| 2 | 締め日が月末以外の Amazonマスター: 三井OLIVE の確定に入っている分を、もう一度引いた | `cardUsageInClosingPeriod`・明細でも `isCardConfirmedByBank` を見る |
| 3 | 見込みの引き落としを処理したあとに銀行の確定メールが届くと、もう一度「まだ引いていない」と出た（押すと二重に引く） | 確定 1 通の「まだ処理していない額」を `ForecastEngine.unhandledBankAmountOf` 1 か所で決め、予想と確認待ちの両方で使う |
| 4 | 口座払いのローンも同じ。予想でも二重に引いていた | 同上。頭金と月々が 1 通で来たら、処理した方だけを外す |
| 5 | 引き落とし日を設定していないカード（「その他」）・カード未設定の分割払いが、予想では引かれるのに確認待ちに出ない。残高の基準日が進むと黙って消えた | 予想に出るカードは全部、確認待ちにも出す（予想と同じ 27 日） |
| 6 | 予定支出・予定入金に時刻が付くことがあり（最初から入っている「今日」のまま保存したとき）、同じ日の出金が先・確認待ち・「残高に入っている」の判定がずれた | 読むときに日付だけにする（以前の行も直る。ID は年月だけなので変わらない）。画面の最初の日付も日付だけ |

あわせて直したもの:
- 確認待ちは直近 62 日だけだったが、残高をそれより長く書き直していないと、62 日より前のものが **予想に入ったまま聞かれず**、次に残高が動いた瞬間に
  黙って消えていた。残高を書いた日より後のものは古くても出す（書き直していれば、いままでどおり 62 日）
- 口座払いのローンの「返済開始」の説明が「この月から予想残高に反映」だった。実際は翌月から（支払いの n−1 の規則）。計算は変えず、文言を直した

確かめ方: 修正の前に作った同じ家計データ（乱数 120 件）を両方に読ませて全項目を比べ、違いがすべて上の理由で説明できることを見た。
回帰の記録（`forecast_snapshot.json`）の変化は確認待ちに増えた行だけ。`parity_hashes.json` は、データを作る手順が確認待ちを処理するので、
データごと変わる種がある（計算の差ではない）。
見送ったもの: 「自由に使える金額」は、予定日を過ぎてまだ確かめていない入金を「入った」と数える（月末の見込みと同じ。確かでない入金を除いた額は
別に出している）。日付が過ぎれば確認待ちに出るので、そのままにした。

## Phase 8 の記録（2026-12-23〜24）

デザインの決まりと部品の一覧は `docs/design-system.md`。ここには、変えた理由・見つけた不具合・見送ったことを書く。

### 進め方
1. 色・文字・余白（`tokens.dart`）と全部の部品の形（`theme.dart`）を先に決め、`main.dart` の直書きをやめた
2. 共通部品（`components.dart`・`form_parts.dart`・`chart_parts.dart`）で、ホーム → 支払い → カレンダー → 入力 → 設定 → 残りの順に作り直した
3. 全画面を撮って見る → 直す → 撮り直す、をくり返した（幅 390・320・PC、文字 1.3 倍、空・大量・マイナス）

金額の計算は変えていない。`lib/domain` に足したのは、画面で差を説明するための読み取り 1 つ（`cardSubscriptionsBesideBillOnDay`）だけ。

### 撮って見つけて直したもの（最初に作った形から変えたところ）
- ホームの案内が、横に置いたボタンに押されて細く折り返す → 狭い画面では操作を文の下に置く
- 確認待ちが「引き落としの確認：」のくり返しで、狭い画面では名前が折り返す → 名前から書く（元の文は `HomeNotice.title` に残る）
- 幅 320・文字 1.3 倍の支払いの一覧で、短い名前でも金額が別の行に落ちて行が高い → 1 行に入るなら横に並べる
- 円グラフの真ん中が年の合計で、まわりの月の内訳と合わない → 月の合計にした。年の合計は別のカード
- 推移のグラフの曲線が、実際には無い値を通っているように見える → 直線にした
- 履歴のグラフは月ごとの額が読めない → 月を押すと内訳が出る

### 見つけて直した不具合
| 起きていたこと | 直し方 | テスト |
|---|---|---|
| やることを題名なしで保存すると、何も起きず理由も出ない | 入力欄に理由を出す | `todo_dialog_test` |
| ゴミ箱の「完全に削除」が、確認も「元に戻す」も無しに消える（「復元」の隣） | 元に戻せるようにした | `undo_operations_test` |
| シートを開いている間の失敗の知らせが、シートの後ろに隠れて読めない | `NoticeHost` がいちばん上に出す | `notice_host_test` |
| 背景がナイトのとき、入金の緑・ログイン・ロックの文字が読みにくい | 緑を濃くした・白いカードの上に置いた | `theme_test` |

### 全画面のコントラストを計算で確かめる（`test/ui/contrast_test.dart`）
写真を目で見ただけでは見落としていた。背景「ナイト」で、支払いの月を変える矢印（1.94）・ゴミ箱の「空にする」（1.78）・ホームの並びの画面の説明（1.94）・
試算の説明（1.94）、どの背景でもカレンダーの前後の月の日付（2.06）が読みにくかった。全部直し、17 画面 × 2 背景で文字 4.5・アイコン 3 以上を
固定した。⚠️ 見ているのは画面だけ（シート・ダイアログは白い面の上なので、色の組み合わせを `theme_test` で見る）

### 見送ったこと
- 設定の一言（「👍」「🔔」など）の絵文字は残した（同梱のフォントに無く、端末の絵文字で出る）
- 収入の内訳の緑と、三井OLIVE の印の緑は同じ系統の色（名前を必ず隣に出しているので区別できる）

### 途中で起きたこと: CI が落ちたまま push した（1a0b1f0）
`1a0b1f0` は、全テストを流したのが 1 つ前の `1d59412` だったのに「全テスト済み」として push し、CI が 1 件落ちた
（予定支出の「今日」を日付だけにしたのに、テストの期待値が時刻つきのままだった。計算の誤りではない）。`5201fa0` で直した。
以後は、全テストの結果に **試したコミットの SHA を一緒に残し、push の前に HEAD と同じか確かめる**。

## Phase 9 の記録（2026-12-24〜）

### 9-1 速さの計測と改善
計測は `test/perf/perf_probe_test.dart`（ふだんは動かない）と `docs/perf/browser_perf.js.txt`。値は `docs/perf/after-2026-12-24.json`。
変更前（`58d564a`）は、同じ環境で作り直して測り直した。

| Dart の計算（通常／大量） | 変更前 | Phase 8 まで | いま |
|---|---|---|---|
| ホームの数字（月末 3 つ・最低残高・足りない日） | 34.3／50.4ms | 36.5／61.5ms | **9.6／15.0ms** |
| 「買ったらどうなるか」の試算 | （機能なし） | 51.5／81.8ms | **17.5／30.1ms** |
| 保存 1 回 | 12.0／29.4ms | 3.8／26.3ms | 4.2／29.9ms |

| 実際の Chromium（通常／大量） | 変更前 | いま |
|---|---|---|
| 開いてからホームの文字が出るまで | 1.07／1.19 秒 | 1.16／1.32 秒 |
| メモリ（JS ヒープ） | 42.6／45.2MB | 45.2／48.1MB |
| 1 回の編集のあと、50ms 以上止まった時間の合計 | 149／216ms | 155／244ms（差は測定のぶれの範囲。大半は描画） |
| 本体の大きさ（gzip） | 1.61MB | 1.75MB |

- **同じ月の予想の行を 1 回だけ作る**（`ForecastEngine._linesMemo`）。1 つの計算の中で、月末・最低残高・足りない日・自由に使える金額が
  同じ月の行を何度も作り直していた。計算はデータか「今」（分）が変わるたびに新しく作るので、古い値は残らない。
  共有した計算と毎回作り直した計算が同じ答えになることを `forecast_shared_calc_test`（13 通りのデータ）で固定。
  月だけで覚える（年を見ない）ように壊すと落ちることも確かめた
  ⚠️ これで落ちたテストが 1 件あった（`forecast_change_card_test`）。取引を通さずにデータを直接書き換え、計算を作り直さずに聞いていた。
  アプリでは取引・取り込みのたびに作り直されること（`householdCalcProvider`）をテストに足し、期待値は変えずにテスト側の伝え方を直した
- **起動の描画を 1 回に**（`main.dart`）。Phase 5 で読込を待たずに描くようにした結果、空の画面 → ホームの 2 回描き、0.2 秒遅くなっていた。
  読込を最長 0.4 秒だけ待つ（長引いたら、これまでどおり読み込み中の画面を出す）。残りの差（約 0.1 秒）は、増えた機能の分の大きさと描画
- ⚠️ この環境には画像処理装置が無く、描画が実機より重く出る。**実機の速さは確かめていない**

採らなかったもの:
- 変わった項目だけの保存（差分保存）: 大量データでも保存の書き込み自体は 1 回 6ms。いまの「全部そろったときだけ有効」の仕組みを崩してまで
  縮める値打ちが無い（優先順位はデータの保護が先）
- 請求の月の判定などの追加の記憶: 予想 1 回が約 10ms で、データの変更ごと・1 分ごとに 1 回だけ。古い値が残る危険の方が大きい

### 9-2 長時間の起動
Chromium の時計を 8 時間進めた（大量データ・Google 未連携）: メモリ 23.6 → 25.4MB、通信 0、端末への余分な書き込み 0、例外 0。


### 9-3 総合テストの対応表
| 項目 | 確かめ方 |
|---|---|
| 大量データ | 明細 2,000 件・シフト 400 件（9-1）、画面は `capture_test` の「大量」 |
| 長時間の起動 | 9-2。日付をまたぐ動きは `forecast_month_turn_test`・`screen_clock_test` |
| 複数タブ | `tabs_test`（乱数で 3 タブを混ぜる）＋実際の Chromium で 2 タブ（`docs/perf/browser_tabs.js.txt`） |
| オフライン・通信失敗・返ってこない通信 | `sync_coordinator_test`・`timeout_client_test`・`gmail_sync_safety_test`・`drive_push_pull_test` |
| 認証期限切れ・拒否 | `token_rejection_test`・`google_auth_recovery_test`・`silent_auth_test` |
| 保存容量不足・保存途中の終了・再起動と復旧 | `storage_recovery_test`（書き込みの何件目で止まっても）・`import_atomic_test`・`save_retry_stamp_test`・`startup_phase_test` |
| 読めないデータ | `startup_phase_test`＋実際の Chromium（読めない値を入れて起動 → 復旧の画面。家計のキーは変わらない） |
| 以前の版からの移行 | `fixtures/backups/`（6 つの版の書き出し）・`salary_migration_test`＋下の版の入れ替え |
| 二重操作・古い画面 | `double_receipt_test`・`stale_screen_test`・`edit_check_test`・`reviewer_concurrency_test` |

**版の入れ替え**（`docs/perf/browser_upgrade.js.txt`、実際の Chromium、同じ端末の保存のまま）: 公開中の版（`58d564a`）→ 新しい版 →
公開中の版 → 新しい版。それぞれで 1 回だけ「やること」を編集した。変わったキーは「やること」と変更時刻、新しい版が足した 4 つ
（`reserve_amount`・`salary_receipts`・`store_revision`・`newer_fields`）だけ。公開中の版に戻しても、足したキーは消えず、例外も 0。

確かめていないもの: 実機（iPhone・Android・Mac）、Chromium 以外のブラウザ、本物の Google との通信（Gmail・ドライブ・カレンダー）、
本人の実際のデータ。Service Worker での配信の切り替えは、仕組みを変えていないので見ていない。

### 9-4 見つけて直した不具合: Google カレンダーに、どこからも消せない予定が残る
予定をカレンダーに書き出している間（通信中）に、その予定を消す・直す・取り込みで置き換えると、書き出しで作った予定の ID を
どこにも記録できず、予定だけがカレンダーに残っていた（直したときは同じ予定が 2 つになる）。シフトは以前から消していたが、予定は残していた。
Phase 7 の「元に戻す」で起きやすくなっていた。記録できなければ、作った予定を消す。
テストは `google_calendar_sync_test`（通信を差し替え。直す前は 3 件とも落ちる）。

## Phase 10 の記録（2026-12-24〜）

### 10-1 下調べ（機械的に確かめたもの）
- **依存関係**: 変わったのは provider → `flutter_riverpod` の入れ替えだけ
- **使われていないコード**: どこからも参照されない宣言を探し、1 つ（`ForecastChangeState.hasReasons`）を消した。import されないファイルは無い。
  テストからだけ使う計算の入口（`thisMonthBreakdown` など 9 つ）は、手計算のテストの基準なので残す
- **秘密情報・個人情報**: 公開中の版からの全コミットで、足した行にメールアドレス・トークン・鍵の形をした文字列を探した。
  例のアドレス（`someone@example.com`）と、解析に使う発送メールの差出人だけ
- **機能の抜け**: 変更前の設定の画面の文言 81 個を照らし合わせた。無くなったのは、削除を頼まれた「メールから予定」の 2 つだけ
  （ほかは言い換え・統合で、同じ機能が残っている）
- **変更後の画面**: `docs/screenshots/after/`（変更前と同じ名前。架空のデータ）。並べて、金額が同じことを見た

### 10-2 公開中の版との金額の突き合わせ（2026-12-24）
**方法**: 乱数で作った架空の家計データ 300 件を公開中の版の形（形式 1）で書き出し、公開中の版（`58d564a`）と新しい版の両方に取り込ませて、
4 か月の見込みの行・確認待ち・カレンダーの引き落とし・月ごとの支出と収入・給料・年の合計を比べた（道具は手元だけ。リポジトリには入れていない）。

- **月ごとの支出・収入・給料・年の合計は 300 件すべて同じ**
- 見込みの行が同じ家計は 249 件。違う行は全部、次のどれかだった（説明できない違いは 0）:

| 理由 | 記録 |
|---|---|
| 締め日を過ぎた分割の初回・カード払いの頭金を、正しい請求の月に入れる | 7e |
| 先月までの、残高を書いた日より後でまだ処理していない行を残す | 7b-2 |
| 三井OLIVE の確定に入っている Amazon を二重に引かない／処理済みの確定・請求を二重に引かない | 7 の独立レビュー |
| 残高を書いた日と同じ日の、時刻つきの予定（日付だけで比べる） | 7 の独立レビュー |
| 月末払いで同じ月に 2 回入る給料を、別の給料として扱う | R4 |
| 同じ請求の月に銀行の確定が 2 通ある（下で直した） | ここ |

- 確認待ちの違いも全部、意図した変更（カード払いの定期を額に足す・カード未設定の分割も聞く・上の表のもの）だった

**ここで見つけて直した不具合**（公開中の版にもある。`forecast_pending_gaps_test` の手計算のテストが、直す前に落ちることを確かめた）
1. 同じカードの同じ請求の月に銀行の確定が 2 通あり、間に残高を書くと、先に落ちた 1 通まで見込みでもう一度引いていた
   （90,000 円のはずが 86,000 円）。請求を「いちばん遅い確定の日付」1 つで見込みに入れていたため。1 通ごとに残高を書いた日と比べる
2. 2 通の落ちる日が月をまたぐと、合計を遅い方の月に置き、今月末が多く見えた（41,510 円のはずが 100,000 円）。落ちる日ごとの行にした
   （先に落ちる分の行のキーは `bank:<確定の ID>`）

**足した性質のテスト**（`forecast_handling_invariant_test`）: 確認待ちを予想どおりに全部処理しても、月末の見込みは 1 円も変わらない。
上の 1・2 と、カード払いの定期を確認待ちに足す所を外すと、どれも落ちる。
💡 残る制限: PayPay からの入金は確認待ちに出ず、銀行の入金のお知らせで受け取る。お知らせが来る前にほかの操作で残高の基準日が進むと、
受け取るまで見込みから外れる（少なく見える側。公開中の版と同じ）

### 10-3 独立したレビュー（2026-12-24）
`b029577` を、実装の経緯を知らないサブエージェント 1 つに見てもらった。データが壊れる新しい問題は無く、指摘は 6 件。
**6 件とも再現できたので、全部直した**（どれも、直した所を元に戻すとテストが落ちることを確かめた。21 か所）。

| # | 起きていたこと | 直し方 | テスト |
|---|---|---|---|
| 1 | 同じ日に同じカードで同じ額の買い物が 2 件あり、片方を分割払いにすると、**もう片方の明細が消える**（分割払いも 1 件しか作れない）。カード・額・日付で「もう分割にした買い物」と見分けていたため | 分割払いに、もとの明細の ID を持たせる（`Installment.sourceIds`）。以前のデータには無いので、最初に合った明細 1 件を記録する | `installment_sources_test` |
| 2 | 残高を長く書き直していないと、古い確認待ちを **1 件処理しただけで、残りが聞かれずに消える**（見込みからも消える）。さかのぼる起点が残高の基準日で、1 件引くたびに今日へ進むため | 起点を「本人が残高を入力した時刻」にする | `forecast_pending_gaps_test`・`forecast_handling_invariant_test`（残高が 20〜200 日前の家計でも確かめるようにした） |
| 3 | 引いた請求のカード名を変えると、処理済みの印が外れて **もう一度確認待ちに出る**（押すと二重に引く）。「確認した」請求は見込みでも二重に引く | 印・履歴の行・デビットの記録・選んだ請求の月・ゴミ箱の明細も、新しい名前に張り替える。同じ月の請求が片方だけ処理済みの 2 枚は、まとめずに理由を出す | `card_rename_handled_test` |
| 4 | 口座払いのローンが同じ名前で 2 本ある・カードと同じ名前だと、日付と処理済みの印が混ざる | 名前ではなく ID で見る | `same_name_loan_test` |
| 5 | 別のタブが引き受けたあとも、止まったタブが残高不足・給料日の予定をカレンダーに書く（同じ予定が 2 つになる） | 引き受けられたタブでは、まとめての書き出しをしない | `tabs_test` |
| 6 | 表示だけのずれ 3 つ: 引き落としを反映すると「残高を◯日書き直していません」が消える／処理した請求の分割が「うち分割払い」に残る／取り込みの失敗から戻したあとも「保存できていない変更がある」になる | それぞれ、残高を入力した時刻・予想に出ている行・端末に入った時点で見る | `home_view_model_test`・`tabs_test` |

- 1・2・3・4 は公開中の版にもある
- 3 の「まとめない」は、印が「カード × 請求の月」に 1 つしか無いため。まとめると、処理していない方の額まで処理済みになって消えるか、
  引いた分がもう一度出る。額で割り振る案は、確定の額とずれたときに説明できないので採らなかった
- `Installment.sourceIds` は形式 3（未公開）に足した。公開中の版で開いて保存し直しても消えない（`newer_fields_test`）
- 計算の記録（`parity_hashes.json`）は 84 件で変わった。変わったのは「残高を書いてから何日か」だけで、それを以前の数え方に戻すと全件一致する

### 10-4 レビューの対象外だった所を自分で見る（2026-12-24）
10-3 のレビューが見ていなかったシフトの CSV・画像からの読み取り・決まった支払いと予定の Repository を読み直した。直したのは CSV の 2 つ（どちらも公開中の版にもある）:

1. **「シフトを全置換」で、カレンダーに書いた予定がどこからも消せなくなる**: 全部を作り直すので、シフトが覚えていた予定の ID が失われていた。
   同じシフト（日付・勤務先・時刻）は ID・予定の ID・CSV に載らない設定（交通費の月の上限など）を引き継ぎ、置き換えで無くなったシフトの予定は消す。
   💡 新しく入ったシフトをカレンダーに書かないのは、以前のまま（別の端末の CSV なら、その端末が同じカレンダーに書いた予定と 2 つになる）
2. 勤務先の名前に「,」「"」があると、書き出した CSV を読み直せない（列がずれて、その勤務先のシフトが全部「読めませんでした」になる）。値を "" で囲む

**直したあとの確かめ直し**
- 10-2 と同じ 300 件で、10-3 の修正の前と後を比べた。見込み・確認待ち・カレンダー・支出・収入は 300 件とも同じ
- 乱数の操作（27 種類）を 2 つ続けて行い、1 つ目だけを元に戻す確認を 300 回: 268 回は「2 つ目だけを行った状態」と一致、32 回は重なる変更なので
  戻すのを断った。一致しなかった 3 回は、2 つの操作が同じ相手（同じ分割払いを 2 回消す・同じ給料を 2 回受け取る・同じ引き出しを 2 回消す）で、
  2 回目が何もしていないため。比べる相手（2 つ目だけ行った状態）の方が違うので、不具合ではない
- 続けて 25 回操作して、保存 → 読み直し・書き出し → 取り込みをしても、中身と金額は同じ（25 件）

### 10-5 2 回目の独立レビュー（2026-12-24）
10-3・10-4 の修正が入った `dea5162` を、もう 1 つのサブエージェントに見てもらった（画面の層と、1 回目の修正そのもの）。
指摘は 14 件と、読んだだけの気づき 4 件。**14 件ともそのとおりだったので（計算・画面の動きは再現して）、全部直した**（公開中の版にもあるものは ※）。

| # | 起きていたこと | 直し方 | テスト |
|---|---|---|---|
| 1 ※ | **残高を動かしただけで、まだ処理していない引き落としが見込みから消える**。200,000 円の口座に 80,000 円の確認待ちがあるとき、ATM で 10,000 円下ろすと、月末が 110,000 円ではなく 190,000 円になる。引き出し・「引く」・入金・予定支出の支払いで同じ。予想の起点が「残高が最後に動いた日」だったため | 起点を「本人が残高を書いた日」（`balanceWrittenAt`）にする。確認待ちがさかのぼる起点と同じになる | `forecast_handling_invariant_test`（1 件処理するごとに確かめる・ほかの操作で残高を動かす） |
| 2 ※ | 「記録のみ」の明細・銀行の引落確定を分割払いに変えられ、同じ買い物を 2 回数える | どちらも変えられない（画面にも出さず、取引でも断る。`canConvertToInstallment`） | `review_second_test` |
| 3 ※ | ローンの頭金に支払日が無いと、頭金を黙って捨てる（編集では見込みに入らないまま保存する） | 理由を出して断る | 同じ |
| 4 ※ | 繰り返しシフトが時給の変わる日をまたぐと、全部が最初の日の時給になる | 時給の欄を変えていなければ、その日の時給で足す（またぐときは画面で案内する） | 同じ・`review_second_screens_test` |
| 5 ※ | 給料の期間の画面が「見込みに反映されます」と書いているが、入れてあるシフトの時給は変わらない（入れたときの時給を残す決まり） | 文を直した（計算は変えない） | — |
| 6 ※ | 勤務先が見つからないシフトを開いて保存しただけで、手当と元の勤務先の記録が消え、給料が減る | 勤務先を選び直していなければ残す | `review_second_test` |
| 7 | 分割払いの追加で、回数に「1,2」と打つと画面が落ちる | 保存のときと同じ読み方にする | `review_second_screens_test` |
| 8 ※ | 診断の読み込み中に外側を押して閉じると、読み終えたときにアプリの画面ごと閉じる | 読み込み中と結果を 1 つのダイアログにする | 同じ |
| 9 ※ | やることの「くり返し」を選んでも何も起きない | 済みにしたら次の回を 1 つ足す（下の判断） | `todo_repeat_test` |
| 10 ※ | 期間に選んだ曜日が無い繰り返しシフトは、何も言わずに閉じる | 理由を出す | `review_second_test` |
| 11 | カードをまとめられない案内が、まだ引き落とし日前でも「確認待ちで処理して」と書く（確認待ちに出ていないので処理できない） | いつ確認待ちに出るかを書く | 同じ |
| 12 ※ | 名前を変えた勤務先のシフトを CSV で書き出して読み直すと、前の名前の勤務先ができる（全部の行が重複でもできる） | いまの名前で書き、前の名前でも同じシフトとみなす。勤務先は、つなぐ先の無いシフトを足したときだけ作る | 同じ |
| 13 ※ | 収入の内訳の明細が文字の順（12/10 が 12/3 より前）・交通費の月の上限があると明細の合計が合わない・取り消しの案内の残高がデビットの利用を引く前 | 日付の順・上限を超えた分を 1 行にする・ホームと同じ額 | 同じ |
| 14 | メールの ID が無い以前の明細から作った分割払いに、同じメールが ID つきで届くと、もう一度足す | カード・額・時刻の控えでも同じ買い物とみなす | 同じ |

気づき 4 件も直した: ブラウザ版は通知を出せないのに「前日と当日にお知らせします」と書いていた／手で足した明細の日付が「支払日」になっていた（入れるのは利用日）／
目標貯金・カードの締め日と引落日の編集に、別のタブで変わっていないかの確認が無かった。

**判断したこと**
- 1 の修正で、入金の前の「先に引き落としを確認してください」の案内（`confirmDrawsBeforeDeposit`）を外した。書いてあった「反映すると見込みから外れます」が、
  もう起きないため。確認待ちの一覧と、入金の画面の動きはそのまま
- 1 では、着いたかを聞く画面が無い PayPay の出金だけ、これまでどおり「予定日を過ぎて残高が動いたら外す」。残すと、銀行のお知らせが来ないとき、
  残高を書き直すまで見込みが多いままになる
  勤務先を 1 つも登録していないときの給料も同じ扱いにした（確認待ちは勤務先ごとに聞くので出ない）。⚠️ これは 1 を直した直後の自分の見直しで
  見つけた。最初の直し方では、給料日のあとに入金を手で足すと、同じ給料をもう一度足して見せていた（コミット `9277ab6` だけにあり、push していない）
- ⚠️ 1 は、**確認待ちをためたまま残高を動かしていた人の見込みを下げる**（引かれていなかった分が引かれる）。確認待ちで「引く」か「確認した」を押せば合う
- 9 は、選択肢を消すと入れてある設定の意味が無くなるので、書いてあるとおりに動く方にした。済みを取り消したら、手を付けていない次の回だけを外す
- 計算の記録（`parity_hashes.json`）は 2 回取り直した。1 の分は、起点の 2 か所だけを元に戻すと以前の記録と全件一致する。13 の分は、
  `income.dart` だけを元に戻すと全件一致する。変わったのがほかの所ではないことを、この形で確かめた
- 直した所を 1 つずつ元に戻すと、対応するテストが落ちることを確かめた（36 か所。分割の回数のテストは、最初は直す前でも通ってしまったので書き直した）

**直したあとの確かめ直し（`2997a4d`）**
- 全テスト（UTC・東京とも 2,128 件。185 件は記録用などで飛ばすもの）・解析のエラーと警告 0・Web のビルド
- 実ブラウザ（Chromium）: 全部の画面を開く・2 つのタブ・公開中の版との行き来・読めないデータの保護で、アプリのエラーは 0
- 10-2 と同じ 300 件で、10-3 の前と比べた。月末の見込みが変わったのは 241 件。**起点の 2 か所だけを元に戻すと 300 件とも一致する**ので、
  変わった理由は 1 番だけ。支出・収入・確認待ちの一覧は 1 件も変わっていない
- いまの確認待ち 1,720 件のうち 1,640 件は、公開中の版でも確認待ちに出ている（残り 80 件は、10-2 で理由を確かめた意図した変更）。
  つまり、見込みに戻ってくるものの大半は、本人がすでに「まだ処理していない」と見えているもの

**そのあとに直したもの**
- 勤務先を登録していないときの給料（`a67bad9`。上の「判断したこと」）。あわせて「確認待ちを全部処理したら、今日までの日付の行は見込みに
  残らない」を乱数の家計 60 件で確かめるようにした（残る行は、どこでも聞いていない行）
- `e4fde68` の CI の失敗（`72ad781`）: 計算の間違いではなく、1 つのテストが 30 秒を超えて打ち切られていた。確かめる中身を変えずに細かく分けた

### 10-6 GPT の最終レビュー F1〜F9（2026-12-24）
対象は `3b24d7f`、比較元は `58d564a`。GPT のテスト 13 件を、直す前のコードでそのまま流して 9 件の失敗を確かめてから直した。
設計・採らなかった案・互換は `docs/bill-and-debit-design.md`。

**採否**: 9 件とも、コードと照らしてそのとおりだったので採用した（F1 だけが今回の刷新で入れた不具合。ほかは公開中の版にもある）。

| | 起きていたこと | 直し方 | テスト |
|---|---|---|---|
| F1 | 残高から引いた手入力のデビットがメールに置き換わると、もう一度引く | 「引いた印」を「引いた額の台帳」として読む | `gpt_final_test`・`mail_replacement_test`・`debit_ledger_invariant_test` |
| F2 | 2 枚とも処理してからまとめ、片方を取り消すと、もう片方まで変わる | 同じ月の 2 件目を別の請求（`#2`）として残す | `gpt_final_test`・`card_settings_change_test` |
| F3 | まとめ先の締め日で、処理済みの利用をもう一度引く | 処理した請求の中身の行き先を書き留める（`chargeLinks`） | 同じ・`card_settings_invariant_test` |
| F4 | 残高を一度も入力していないと、1 件処理しただけで残りが消える | 動かし始めた時を残す（`balanceStartedAt`） | `balance_never_entered_test` |
| F5 | 同じ額・同じ時刻のデビット 2 件が 1 件になる | 台帳で 1 件ずつ数える | `debit_ledger_invariant_test` |
| F6 | デビットの名前を変えると、もう一度引く | 支払い方（`CardType`）を名前から切り離す | `card_settings_change_test` |
| F7 | 残高を入力する前の、同じ日のデビットを引く | 時刻のある利用は時刻で比べる | `gpt_final_test` |
| F8 | 定期だけのカードを外すと、見込みにあるのに確認待ちに出ない | 見込み・確認待ち・カレンダーが同じ請求の一覧を使う | 同じ |
| F9 | 確定 2 通の合計を、カレンダーが遅い方の日に出す | 確定は 1 通ごとに、その日に出す | 同じ |

**共通の原因**: 「済んだ」を、済ませたときの記録ではなく、いまの名前・設定・内容から毎回推定し直していた。似た箇所を調べて、次も直した。
- 一覧から外す・引落日を変える・まとめる前に確定が来た月・まとめたあとで届く確定・分割の残りの回で、処理済みの請求が復活する／まだの利用が消える
- デビットで払う定期・ローン・頭金を、翌月のカードの引き落としとして数え、利用の明細が届くともう一度引く（公開中の版にもある）
- メール 1 通が、同じ額の手入力を 2 件とも置き換える
- 「記録のみ」のデビットを残高から引いていた（公開中の版にもある）

**直したあとの独立レビュー**（経緯を知らないサブエージェント。直したコードを見てもらった）: 指摘 8 件。7 件は再現したので直し、1 件は採らなかった。

| # | 起きていたこと | 採否・直し方 |
|---|---|---|
| 1 | デビットの定期・ローンを処理したあとで、消す・支払い方や日付を変えると、届いた明細をもう一度引く | 採用。処理した支払いの内容を残す（いまの `settledAt`） |
| 2 | 実際の額を打って引くと、その額の明細をもう一度引く | 採用。打った額で対応させる |
| 3 | 締め日を間違えて変え、戻しても、確定した請求に入り込んだ利用が見込みから消えたままになる | 採用。確定と中身がぴったり合うときだけ固定する |
| 4 | 支払い方を間違えて三井住友・Amazon にすると、まだの請求が処理済みになる | 採用。同じ |
| 5 | デビットで処理した定期が、クレジットにするともう一度出る（逆も） | 採用。`changeCommitments` |
| 6 | 三井OLIVE と Amazonマスターの片方だけ処理したあとで、合わせた確定が届くと、処理した分もまた聞く | 採用。処理した分だけ外す |
| 7 | 「アマゾン」と付く名前を Amazon とみなす範囲が、以前の 1 か所と違う | **不採用**。Amazon Mastercard は三井住友カードが出していて、以前も 5 か所中 4 か所がこの判定。ずれていた 1 か所の方をそろえた。設定で変えられる |
| 8 | 支払日 1 日の定期の明細が前の月の末日の日付で届くと、2 回数える | 採用。翌月の支払いまで対応を探す |

あわせて、自分で見つけたもの（どれも直した）:
- カードの名前を変えると、1 の記録の名前が古いまま残る
- 引いたあとでメールの方がなくなると、使ったお金が残高に戻る（台帳の行に印を付けて残す）
- 行き先を記録した利用を分割払いに変えると、初回の月がずれる
- 引いた銀行の確定があるカードをデビットに直すと、確定の行を「使った額」として、もう一度引く

**操作を全部混ぜた乱数のテストで見つけたもの**（どれも直した）。3 つの乱数のテストは、カードの設定・デビット・決まった支払いを別々に見ていた。
全部を混ぜ、カードの利用・2 枚をまとめる・残高の入れ直し・前に引いた請求の取り消し・書き出しと読み込みも足して流した:
| 起きていたこと | 直し方 |
|---|---|
| デビットにしている間に名前・締め日を変えてからクレジットに戻すと、引いた利用がもう一度出る・まだの利用が消える | 請求のあるカードとして変えてから、支払い方を戻す |
| 請求が 2 件に分かれている月にカードの名前を変えると、番号が入れ替わり、そのあとの利用が処理済みに紛れて消える | 番号を引き継ぐ |
| 別に引いた支払いを、もう引いた請求のカードに移すと、中身に混ざる（その請求を取り消すと、もう一度聞く） | 処理済みの別の 1 件にする（下の 2 回目のレビューのあと、1 回ずつの記録に変えた） |
| まだの支払いを、もう引いた請求のカードに移すと、見込みから消える（公開中の版も同じ。Amazon の明細の付け替えも） | 引いた額とぴったり合わなければ、別の 1 件として聞く |
| 済んだ支払いを、確定が来ているカードを経由して移すと、もう一度出る | 確定が来ている月でも、済んだことを残す |

**2 回目の独立レビュー**（経緯を知らない別のサブエージェント。`c650f82` を見てもらった）: 指摘 8 件と、関係する 2 件。全部、再現テストで
失敗を確かめてから直した（`test/settled_marks_test.dart`。番号は同じ）。

| # | 起きていたこと | 採否・直し方 |
|---|---|---|
| 1 | 口座で引いた定期をカード払いに直し、カードの名前を変えると、これからの利用が処理済みに紛れて消える | 採用 |
| 2 | まだの支払いを、処理済みのカードの請求（a）・ぴったり合う確定の来た請求（b）・三井住友の確定に入っている Amazonマスター（c）に移すと消える | 採用。確定の額が何の分か分かっているときは、別の 1 件として聞く |
| 3 | 確定が来ていて、まだ引いていないカードをデビットに直すと、確定を残高と請求の両方で引く | 採用。銀行の確定は、デビットのカードの分でも請求として扱う |
| 4 | 口座で引いた回をカードに移したときの「処理済みの 2 件目の請求」が、あとから届いた確定と混ざる（三井住友と Amazon を合わせた確定でも） | 採用。2 件目の請求で表すのをやめた |
| 5 | 確定で引いた請求の定期を 2 本続けて別のカードに移すと、2 本目をもう一度引く | 採用。動かす前に、中身の全部に「この請求で数えた」と残す |
| 6 | 公開中の版で引いたデビットのメールを捨ててあると、新しい版で開いただけで、その額が残高に戻る | 採用。公開中の版の台帳を読むときに 1 回だけ印を付ける |
| 7 | 残高から引いたデビットの定期の明細メールを捨てると、もう一度聞く | 採用 |
| 8 | 引いた定期を、プリペイドを経由して別の支払い方に直すと、もう一度聞く | 採用 |
| 他 1 | 引いた請求のカードに別に引いた分割を移してから締め日を直すと、引いた利用がもう一度出る | 採用 |
| 他 2 | 同じ額のデビットの定期が 5 日以内に 2 本あるとき、明細の届いた方を消すと、まだの方が消える | 採用。消した支払いで数えた明細を覚えておく |

**直し方の中心**: 済んだ支払いを「処理済みの請求」として表すのをやめ、**1 回ずつ印を付けて、どこで数えたかを残す**（`settledAt`。
`docs/bill-and-debit-design.md` §3）。1・4・5・7・8・他 2 は、1 つずつ直すのではなく、この作り替えでなくなった。

作り替えたあとに、レビューの乱数テスト（1 年先の見込みが変わらないことを見る。自分のものとは別の向きから見ている）を流して、さらに見つけたもの:
- 三井住友と Amazonマスターを合わせた 1 通の確定のあとで、片方から支払いを移すと、もう片方の中身をもう一度引く／新しく移した支払いが消える
  → 2 枚で 1 通として見る
- 確定で数えた支払いを全部よそへ移すと、請求そのものがなくなり、「数えた確定がなくなった」とみなして、もう一度聞く
  → いまの状態からではなく、確定の明細がなくなったときだけ、まだに戻す
- 中身を移して額が合わなくなった確定の請求に、まだの支払いを移すと消える → 残した記録から判断する

この見方のテストは、書き直してリポジトリに入れた（`far_forecast_invariant_test`）。種を 4,500 件に増やすと、さらに 7 件で合わなかった。
どれも「確定が来たあとで支払いを動かし、そのあとでカードをまとめる・三井住友と Amazonマスターの組を崩す」もので、原因は 1 つ
（済んだことを額から読み直していて、まとめたあとの額では合わなくなる）:
- カードの設定・名前を変える・まとめる前にも、ぴったり合う確定の中身の全部に「この確定で数えた」と残す（`pinConfirmedBills`）。
  三井住友と Amazonマスターの組が崩れるときのための別の処理（`_keepAmazon`）は、これで要らなくなったので消した
- 「この確定で数えた」は、入っている請求ではなく、**確定のある請求**を指すようにした（組が崩れても、どの確定か分かる）
- テストの方も 1 つ直した: 確定が来たあとに、その請求の月の利用が届くことにしていた（締め日を直したときだけ起きる。確定の額が正本なので、
  その利用は確定に入っているとみなす。公開中の版と同じ）。家計の作り方だけの変更で、期待値の式は変えていない

直した所を 1 つずつ外して、テストが落ちるかを見ている間に、あと 3 つ見つけた:
- 確定で数えた支払いを別のカードに直したあとで、**その確定がほかの月の請求だった**と分かる（引落日を設定した・確認待ちで月を選んだ）と、
  数えた支払いが見込みから消える → 請求に確定がなくなったときと同じに、まだに戻す（`changeRows` を、この 2 つの操作でも通す）
- 同じ月の請求が 2 件に分かれているとき、1 件目の確定で数えた支払いを別のカードに直すと、その確定が 2 件目のものとみなされて、
  2 件目が見込みから消える → 数えたことを残すときに、どの請求の確定かも残す
- 三井住友の利用が 1 件も届いていない月は、確定の額に入りきらない Amazonマスターの 2 件目まで「入っている」とみなして、見込みから
  消えていた → 中身が分からなくても、額で決める

`commitment_change_invariant_test` の種を 1,500 件に増やすと、1 件で合わなかった（支払い方を **デビット → クレジット → デビット** と直した
とき）。デビットの頃に台帳へ載せた行が、クレジットの間も残っていて、請求で払った利用を残高からもう一度引いていた。同じ原因で、あと 3 つ:
- クレジットに直したあとで、その利用のメールがなくなると、残高が減る
- クレジットの頃に請求で引いた利用が、デビット → プリペイドと直すと、残高に戻る
- デビットの確認待ちで処理した支払いの明細が、プリペイドを挟んでクレジットに直すと、請求にもう一度入る

→ デビットでなくなったカードの行は、その場で残高（`currentBalance`）へ移して消す（`_clearReturned`。いまの残高は変わらない）。
プリペイドは「請求はあるが、口座からは引かないカード」として、デビットとの間はいつもクレジットを通す。支払い方の変更を多めに混ぜて
3,600 件流し、合わないものは無い。

どれも手計算のテストを足し（`settled_marks_test`）、直す前のコードで落ちることを確かめた。乱数のテストには、引落日・支払い方の変更と、
前に引いたものの取り消しも混ぜた。混ぜたあとの操作で 3,600〜4,500 件ずつ流して、合わないものは無い。

**直さないと決めたもの**: 三井住友の確定が、三井住友の分だけの額とぴったり合うときも、Amazonマスターの分は入っているとみなす（公開中の版と
同じ決まり。別々に落ちる契約かは、アプリからは分からない）。設定の支払い方を「クレジット」にすれば、別に数える。

**判断したこと**
- カードの ID への全面移行は今回は採らない（`docs/bill-and-debit-design.md` §5 の表）。名前をキーのままにし、推測していた性質を記録にした
- 額から推定するときは、根拠が弱ければ「まだ」の側に残す。確認待ちで聞けば直せるが、黙って済みにすると気付けない
- 残高を一度も入力していない人の、動かし始めた月より前の支払いは見込みに入れない（確認待ちで引けば、その分だけ残高が減る）

**Windows でのテストの失敗**（GPT の環境で 28 件）
| 種類 | 原因 | 直し方 |
|---|---|---|
| 自動バックアップ 8 件 | ファイル名を `/` で切り出していた。**本体の「復元するバックアップを選ぶ」画面の表示も同じ**（Windows では長いパスがそのまま出る） | `uri.pathSegments` で取る |
| タイマーが残る 5 件 | テストの入れ物を `addTearDown` で片付けていて、Flutter 3.47.5 では片付けより先にタイマーを調べる。アプリの不具合ではない | テストの終わりに自分で片付ける |
| 書き出し後の案内 1 件 | 一時フォルダを `/tmp` と決め打ちしていた | `Directory.systemTemp` |
| 時間切れ 14 件 | 1 つのテストが 30 秒を超える（期待値の不一致ではない） | 細かく分ける・`@Timeout` を付ける。確かめる中身は同じ |

CI の Windows は 3 ファイルだけだったので、Linux と同じ全部のテストを 3 つに分けて流すようにした。手元でも GPT と同じ Flutter 3.47.5 で流して確かめた。

**記録との比較（`parity_test`）を更新した理由**: 乱数の家計 120 件で `3b24d7f` と比べ、違いは次の意図した変更だけだと 1 件ずつ確かめた。
- いまの残高と見込みが違う 7 件: 差は全部、「記録のみ」のデビットの合計と一致する
- カレンダー: 確定が 2 通ある請求を、通ごとの日に出す（F9）・カードを決めていない分割払いを出す・同じ日の中の並び順

公開中の版との突き合わせ（10-2 と同じ 300 件）でも、いまの残高が違うのは 12 件で、差は全部「記録のみ」のデビットの合計と一致する。

**確かめ方**: 手計算のテストのほか、操作の順番を乱数で変えるテストを 3 つ足した（カードの設定・デビットの台帳・決まった支払いの払い方）。
どれも「済んだものは、どう変えても、もう一度出ない」「残高は、引いた分だけ減る」を 1 手ごとに確かめる。種を増やして 600〜900 件、
全部の操作を混ぜたもの（`commitment_change_invariant_test` の後半）は最後のコードで 5,400 件、1 年先の見込みで見るもの
（`far_forecast_invariant_test`）は 4,500 件流し、合わないものは無い。途中で 1 件だけテストの方の数え方を直した（終了月を手前にして
無くなった回の処理を取り消したとき、テストの控えに「済み」が残っていた。期待値の式は変えていない）。
公開中の版で書いた乱数のデータ 400 件を読むと、いまの残高が 1 件だけ変わる。残高が動いたあとで届いたデビットのお知らせ 5,004 円を、
公開中の版がどこからも引いていなかったもので、手計算（入力した 989,993 から、そのあとの利用と引き落としを全部引く）は新しい版と合う。
同じ形のテストを `settled_marks_test` の 6 に足し、案内（`review-handoff.md` の最後の節の 2）にも書いた。

直した所を 1 つずつ外す・変える（154 通り）と、どれかのテストが落ちることも確かめた。落ちなかったものには手計算のテストを足し
（`settled_payments_test`・`settled_marks_test`）、外しても結果の変わらない処理は削った。
⚠️ 同じことをするときは、**何も外さない状態で通ることを最初に確かめる**。1 件でも元から落ちていると、全部「落ちた」に見える（実際に踏んだ）。

### 10-7 GPT の再レビュー R1〜R8（2026-12-26）
対象は `5461c47`。F1〜F9 は元の再現条件で全部直っていると確認された。追加のテスト 58 件のうち 12 件が失敗し、8 種類の不具合が見つかった。
直す前のコードで 58 件をそのまま流し、同じ 12 件が、報告書と同じ値で失敗することを確かめてから直した。設計は `docs/bill-and-debit-design.md` §9。

**採否**: 8 件とも採用（金額は、残高 100,000 円から始めた架空のデータ。残＝いまの残高・末＝今月末の見込み・待＝確認待ち）。

| | 直す前（`5461c47`） | 正しい値＝直したあと | 直し方 |
|---|---|---|---|
| R1（D1） | 残・末 95,000 | 残・末 92,000 | もう残高から引いた明細は、メールがなくなっても残す |
| R2（T3） | 残・末 100,000 | 残・末 97,000 | まだ引いていない利用を台帳（引いた額）に載せない。どの請求で数えたかの印で表す |
| R3（B1・C1） | 末 70,000・待 0 | 末 60,000・待 10,000 | 確定 1 通を、どの処理が何円分済ませたかを残す |
| R4（B2） | 末 40,000・待 30,000 | 末 70,000・待 0 | 引いた確定は、メールがなくなっても残す |
| R4（以前の版のデータ） | 末 94,000・待 3,000 | 末 97,000・待 0 | カード・日付・額の合う請求がちょうど 1 つのときだけつなぐ。決まらなければ、決めつけずに知らせる |
| R5（C7・C8） | 末 97,000・待 0（逆順だと 94,000・3,000。カレンダーはどちらも 3,000） | 末 94,000・待 3,000・カレンダー 6,000 | 同じ取引かは、まずメールの ID で見る |
| R6（D3） | 残・末 92,000（手入力が消える） | 残・末 89,000 | なくなる前に一緒にあった手入力を覚えて、戻っても置き換えない |
| R7（C2） | 末 50,000・待 40,000 | 末 60,000・待 30,000 | R3 と同じ記録を、中身が動く前に残す |
| R8（C4） | 末 92,000・待 3,000 と 5,000 | 末 95,000・待 5,000 | なくなった確定が何を数えていたかを覚え、同じ請求・同じ合計で戻ったら、もう一度数える |

**共通の原因**: 「分かっていたことを書き留めず、いまの一覧から毎回推定し直していた」。推定していた 3 つ（メールがなくなった明細・処理済みの額の
割り当て・取引の同一性）を、記録に変えた。書き出しの形式は 5。

**カードの ID への全面移行**: GPT も見送りを妥当と判断。R1・R3・R4 は直らないので、今回も行わない。

**テストの期待値を変えたもの（同じ理由で 2 か所）**: `settled_marks_test` の「7 残高を動かす前でも、デビットの定期の明細は、メールがなくなっても残る」と、
乱数の `debit_ledger_invariant_test`（メールがなくなった利用も、使ったお金に数える）。
まだ残高を動かしていないとき、明細のメールを捨てると残高が 980 円戻り、同じ 980 円をもう一度聞いていた（合計は合う）。R1 と同じ決まり
（使ったお金は、メールを捨てても戻らない）にそろえたので、残高は減ったまま・もう聞かない、に変えた。月末の見込みは前と同じ。

**似た箇所を調べて見つけたもの**（どれも直した）。8 件を直したあとで、メールがいつ・どれが・どの順になくなっても戻っても金額が変わらないことを見る
乱数のテスト（`mail_loss_invariant_test`。最初は 7 つ、いまは 11 の性質）を作り、操作の種類を増やしながら流した:

| 起きていたこと | 直し方 |
|---|---|
| 定期を払ったデビットの利用が、カードをクレジットに直したあとでなくなって戻る（手入力を消して戻しても）と、定期と利用を両方数える | その利用で何を払ったかも覚える |
| 確定がなくなっている間に、入っていた定期の方を引き、確定が戻って、またなくなると、引いた定期をもう一度聞く | 引いた支払いの印は書き換えず、確定の側に「何円分」とだけ残す |
| 確定がなくなっている間に見込みの方で引き、確定が戻ってから取り消すと、確定と定期を両方聞く | 見込みで引いた額だけを確定から外す（差まで済みとみなさない） |
| 見込みを引いて定期を動かし、残りの分だけの確定が届いてから取り消すと、動かした定期がどこからも引かれない | 確定が残りの中身とぴったり合うなら、まだに戻す |
| 請求が 2 件ある月に確定が 2 通届くと、1 通だけのときは合っていた方も外れて、もう一度聞く | 額のちょうど合う 1 通ずつを、先に対応させる |
| ローンの請求元の確定が同じ月に 2 通あり、引いた方を消すと、もう 1 通が引かれないまま消える | 「確定で数えた」印を、「その確定を引いた」と読まない |
| 送り直された同じ内容の確定が、2 通とも消えて戻ると、別の方が選ばれて請求の行き先が変わる | 記録のある方・先に届いた方を選ぶ（取得の順番で変わらない） |

**直したあとの独立レビュー**（作っていない別の Claude に読ませた）: 7 件のうち 6 件（V1〜V6）を採用。V7（カード会社の「請求予定」が、引き落とし日の
利用としても数えられる）は、公開中の版からある仕様なので、本人に確かめてから。表は `docs/bill-and-debit-design.md` §9-9。

V5（メールがなくなっている間に支払い方・カードの設定を変えると、戻ったときに二重・数え忘れ）は、操作ごとに条件を足さず、「なくなった明細を元に戻して
から変え、もう一度なくす」という 1 つの決まりにした（`withLostRows`）。性質 ⑨「なくなっている間に変えても、なくさずに変えたのと同じ」を乱数の
テストに足して流したところ、メールの消失と関係なく起きていた不具合も 4 種類見つかり、直した（同じ月に 2 件の請求がある・三井住友と Amazonマスターの
両方がある、が重なったときだけ。同じ §9-9）。

| 流した乱数のデータ | 結果 |
|---|---|
| 20000〜23119 から 480 件 | 6 件失敗 → 原因を直した |
| 30000〜33119 から 480 件 | 3 件失敗 → 直した |
| 40000〜43119 から 480 件 | 4 件失敗 → 1 件は直した。3 件は、合計の合わない 2 通の確定の片方がなくなる場合で、どちらとも決められない（§9-7。テストの対象から外した） |
| 50000〜53119 から 480 件（直したあとの、初めて使うデータ） | 全部成功 |
| 60000・70000・80000・90000・100000・110000 台から 480 件ずつ | 7 件失敗 → 直した（うち 1 件は、メールの消失が無くても 21,000 円が消えるもの） |
| 120000 台から 480 件 | 全部成功 |
| 130000・140000・150000・160000 台から 480 件ずつ | 1・0・2・1 件失敗 → 直した |
| 170000・180000 台から 480 件ずつ（直したあとの、初めて使うデータ） | 全部成功 |

失敗した種は、直したあとで全部流し直して、成功することを確かめている。見つかったものの一覧は §9-9。**メールの消失が無くても起きる 2 件**は、公開中の版
（`58d564a`）と `5461c47` でも同じ操作で起きることを確かめた（公開中の版: 980 円の定期を口座振替に直すと、確認待ちに 980 円が 2 件増える・
見込みで一部を引いた三井住友の確定が、見込みから 21,000 円分なくなる）。

ここで見つかった不具合（買い物が 1 件増えただけで、もう払った分をもう一度聞く）は、操作ごとに足していた「先に固定する」処理の漏れだった。固定する処理を
`keepCounted` の 1 か所にまとめ、明細・支払いを増減する入口を全部そこに通した（個別の処理 2 か所は消した）。

**2 回目の独立レビュー**（別の Claude に、上の修正が全部入ったコードを読ませた）: 9 件の再現する不具合を、全部採用して直した。共通の原因は、R3 と同じ
「確定 1 通のうち何円分が済んだか・どの支払いが入っているかを、中身が変わったあとで推定し直していた」。表は `docs/bill-and-debit-design.md` §9-10。
手計算のテストは `partly_paid_bills_test`（75 件。このうち 47 件は、`5461c47` では失敗する。落ちないものは、変わってはいけない側の確認）。

そのあと、レビュー側が使った操作（確定のあとで中身が増える・確定の送り直し・分割にする・小さい金額）を `far_forecast_invariant_test` に、性質 ⑩⑪ を
`mail_loss_invariant_test` に足して、初めて使うデータで流した。

| 流した乱数のデータ | 結果 |
|---|---|
| `mail_loss` 200000 台から 480 件 | 3 件失敗 → 直した |
| 同 210000 台から 480 件 | 全部成功 |
| 同 220000 台から 440 件（⑪ を足した） | 1 件失敗 → 1 つの請求に 2 通の確定が来て、片方だけ替わった場合で、決められない（§9-7。⑩ の対象から外した） |
| 同 230000 台から 400 件 | 1 件失敗 → 直した |
| 同 240000・250000 台から 400 件ずつ（直したあとの、初めて使うデータ） | 全部成功 |
| 同 260000 台から 360 件 | 2 件失敗 → 1 件は直した。1 件は、同じ月に請求が 2 件ある場合の聞き方の違いで、合計は同じ（§9-7） |
| 同 270000 台から 400 件 | 全部成功 |
| 同 280000 台から 380 件・290000・300000 台から 400 件ずつ | 3 件失敗 → 1 件は直した。2 件は決められない形（§9-7。テストの対象から外した） |
| 同 310000 台から 360 件（最後のコードで、初めて使うデータ） | 全部成功 |
| `far_forecast` 5 種類 × 3,300 件 | 全部成功 |
| 同 7 種類（引き落とし日 31 日・Amazonマスターへの変更を足した）× 2,700 件 | 2 件失敗 → 直した |
| 同 7 種類 × 1,500 件（最後のコードで、初めて使うデータ） | 全部成功 |
| レビュー側の「使った額だけ減る」テスト 23 種類 × 3,100 件 | 20 件が違う → 3 件は直した。17 件は決まりどおり（下） |
| 同 23 種類 × 1,400 件（最後のコードで、初めて使うデータ） | 7 件が違う。どれも決まりどおり（下） |
| 1 回目の独立レビューの乱数（デビット）を、初めて使うデータで | 見つかった 1 種類を直した。最後のコードで、初めて使う 4,000 件は全部成功 |
| 同（カードの設定）を、初めて使うデータで | 見つかった 2 種類を直した。残りは下 |

「決まりどおり」は、どれも §9-7 に書いた、確定の来ている月にあとから分割の回が入った・本人が消した買い物は取り消しても聞かない・ゴミ箱から戻した明細は
残す・同じ月に請求が 2 件あるカードに時刻だけ違う同じ額の確定が届いて前の方がなくなる、のどれか。

最後の行（カードの設定）で残る違いは、三井住友のカードが 2 枚ある（まとめる・名前を変えるで 2 枚になったものを含む。どちらの確定に Amazonマスターの分が
入っているか決められない。最後のコードで 1,500 件中 28 件）か、三井住友の分だけの確定が届く（実際の確定は Amazonマスターと合わせた額。三井住友の確定には
Amazonマスターの分も入っているとみなす決まりなので違いが出る。同じ 1,500 件で 70 件、`5461c47` では 76 件）か、確定が来たあとの月に買い物の知らせが
遅れて届く、のどれか。

### 10-8 GPT の第 4 回レビュー A〜E・S（2026-12-26）
対象は `e826ef9`。判定は「保留」。F1〜F9・R1〜R8 は元の再現条件で全部合格し、独自のテスト 121 件のうち 27 件が一致しなかった。
直す前のコードで 121 件をそのまま流し、同じ 27 件が同じ値で失敗することを確かめてから直した。設計は `docs/bill-and-debit-design.md` §10。

**採否と、直す前・直したあと**（残高 100,000 円から始めた架空のデータ。末＝今月末の見込み・翌＝来月末・待＝確認待ち）

| | 起きていたこと | 公開中の版 | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|---|---|
| A 名前の変更（30,000 は引いた・10,000 はまだ） | 引いた請求をもう一度引く | 末 70,000・待 10,000 と 30,000 | 末 30,000・待 10,000 と 30,000 | 末 60,000・待 10,000 |
| A 統合（引いた方を、まだの方へ） | 同じ | 末 70,000・待 40,000 | 末 30,000・待 40,000 | 末 60,000・待 10,000 |
| A 統合（まだの方を、引いた方へ） | **まだの請求が消える** | 末 90,000・待 なし | 同じ | 末 60,000・待 30,000 |
| A 両方引いて統合し、片方を取り消す（10,000／30,000） | 取り消した額と合わない | 末 70,000・待 40,000／末 90,000・待 なし | 末 30,000・待 40,000／末 90,000・待 なし | 末 60,000・待 10,000／末 60,000・待 30,000 |
| B 引き落とし日の、確定と同じ額の手入力 | 買い物が消える | 翌 97,000 | 翌 97,000 | 翌 94,000 |
| C 同じ日・同じ額の Amazon の注文 | 「記録のみ」になる | 翌 97,000 | 翌 97,000 | 翌 94,000 |
| D1 なくなったデビットのメールを、以前の版が消した | 使ったお金が残高に戻る | — | 残 95,000 | 残 92,000 |
| D2 引いた確定を、以前の版が消した | もう一度聞く | — | 末 94,000・待 3,000 | 末 97,000・待 なし |
| D3 残す明細を、以前の版が消した | 明細がなくなる | — | 残 100,000 | 残 97,000 |
| D4 確定の一部だけ引いた記録を、以前の版が捨てた | 残りが消える | — | 末 70,000・待 なし | 末 60,000・待 10,000 |
| E 読めない `rowPayments` | そのまま取り込む（全額が済んだことになる） | — | 取り込む | 断る（いまの中身は変わらない） |
| S 三井住友の確定が、三井住友の分だけとちょうど合う月の Amazonマスター | 説明と実装が違う | 入っているとみなす | 同じ | 変えない。**文書を直した** |

A〜E は全部採用。S は、公開中の版からの決まり（§4）で、実際の 1 通の確定は 2 枚分を合わせた額なので、実装は変えない。
別々に落ちる契約なら、カードの設定の支払い方を「クレジット」にすれば別に数える。

**GPT の独自テスト 121 件**: 117 件は、入力も期待値も元のままで合格。残る 4 件は、期待値の横に理由を書いて変えた:
- 2 件（N6）: S の説明の誤りから取った期待値。文書の方を直したので、実際の決まりの値にした
- 2 件（形式 5 の見本の、残す明細 `kept`）: 見本（`e826ef9` が書き、公開中の版が書き戻したファイル）に、消えた明細の額がどこにも残っていないので、
  戻せない。形式 5 は公開したことが無い。**同じ操作を、いまの版で書き、公開中の版の本物のコードで書き戻した見本**（`v6.json`・`old6.json`）では、
  元の期待値で全部合格する（往復の 36 件を、2 つの見本の両方で流している）

**同じ原因を調べて見つけたもの**（どれも直した。表は §10-3・§10-4）

| 起きていたこと | 直し方 |
|---|---|
| 分割払いと同じ日・同じ額の確定が、分割の「もとの明細」とみなされて消える（請求が見込みに戻る） | 買い物の明細だけ照合する |
| なくなった確定が戻るとき、同じ日・同じ額の手入力を、その代わりとみなす | 同じ |
| カード会社の「請求予定」でも、B・C と同じことが起きる | 同じ |
| 同じ日・同じ額の確定が 2 通あるカードを以前の版でまとめると、1 通にまとまる | 控えでは別々だった明細は、2 件のまま残す |
| 以前の版で、明細のメールがなくなって戻ると、もう引いた別の手入力と置き換わって、使ったお金が残高に戻る | 置き換えない |
| 新しい版の端末から以前の版が書き出したファイルに、控えが入らない | 端末の保存でも、控えをメモの中に入れる |
| 「残高はそのまま」で済ませた請求のあるカードをまとめると、分けられない | 控えに入れた、明細・定期・ローン・分割のカードの名前で分ける |
| 以前の版の中でメールが届き、そのあとで同じ日・同じ額の買い物を手で足すと、読み直しで 1 件消える | 並んで残っていた手入力は、置き換えない |

**新旧の版を行き来する乱数の物語**: 公開中の版のコード（`58d564a`）を別のパッケージ名で読み込み、同じ操作を「いまの版だけ」と「途中で公開中の版に
持ち替える」の両方で行い、残高・月末・確認待ちを比べた。持ち替え方は、端末の保存をそのまま開く・ファイル・ドライブ、最初から公開中の版、の 5 通り。

| 流した乱数のデータ（どれも初めて使う 150 件ずつ） | 結果 |
|---|---|
| 端末の保存・何度も行き来する（20000 台） | 全部一致 |
| ファイル（20200 台） | 全部一致 |
| ドライブ（20400 台） | 1 件失敗 → 直した（以前の版の中で、メールのあとに同じ内容の買い物を手で足した） |
| 最初から公開中の版（20600 台）・途中で毎回取り込む（20800 台） | 全部一致 |
| ドライブ（22000 台） | 1 件が違う → 決まりどおり（ア） |
| 端末の保存（22400 台） | 1 件失敗 → 直した（定期だけの請求を「残高はそのまま」で済ませ、以前の版でまとめた）。直したあとは全部一致 |
| 毎回取り込む（22800 台）・ファイル（23200 台）・ドライブ（24000 台） | 全部一致 |
| 最初から公開中の版（25000 台） | 2 件が違う → 戻せない（イ） |
| ファイル（25400 台） | 1 件が違う → 戻せない（イ） |
| 毎回取り込む（25800 台） | 1 件が違う → 決まりどおり（ア） |
| 端末の保存・同じ日に同じ額の明細もある（26200 台） | 1 件が違う → 決まりどおり（ウ） |

- ア: 以前の版の中で「残高はそのまま」にした。まとめる前と後のどちらで押したか分からないので、「前に処理した記録があります」と出して聞く
- イ: 以前の版の中だけで（または更新の前に）消えた明細。同じ日・同じ額の確定 2 通を以前の版でまとめた・メールと同じ内容の手入力を以前の版が消した
- ウ: 以前の版の中で、もう引いた月の定期をあとから足した。引いた額に入っていないので聞く（いまの版だけなら、引いた請求に入ったままになる）
- 上の表は、公開中の版だけで使ってもすぐに失われるもの（なくなったデビットの利用など）を起こさない条件で流した。その条件を外すと、
  150 件で 2 件が違い、どちらもイだった

**直したあとの独立レビュー**（別の Claude に、上の修正が入ったコードを読ませた。番号はそのレビューのもの）

| | 見つかったこと | 採否 |
|---|---|---|
| F1 | 名前を使い回したあと（B→C、A→B）、以前の版が 1 通でも取り込むと、B の明細が C のものになって消える。**いまの版だけでも起きる**（B の手入力が、次の取り込みで消えた） | 採用 |
| F2 | 請求が 2 件（`#2`）に分かれたカードの名前を以前の版で変えると、1 件に混ざって、まだの分が消える | 採用 |
| F3 | 以前の版で、済んだ請求に、まだの請求をまとめると、知らせも無く消える（確定で引いた・「残高はそのまま」など 5 つの形） | 採用 |
| F4 | 明細が 40 件ほどある請求は、組み合わせの数の上限に当たって、先の方の明細しか見ない | 採用（合計の表で探す形に変えた） |
| F5 | 名前を変えただけ（まとめていない）なのに、済んだ請求の一部をもう一度聞く | **一部だけ採用**（下） |
| F6 | 名前の入れ替え・使い回しで、印が別のカードのものになる | 採用 |
| F7 | 更新の前から開いていた以前の版のタブで、古いファイルを復元すると、控えが 1 つ古い（2 つのうちの 1 つ。もう 1 つは採用） | 不採用（重さ: 低。以前の版のタブは変えられない。更新のときに全部の端末・タブを開き直すのが安全、と書いた） |

F5 は、何か月も同じような差が続いている・残高を入力した日より前の引き落とし、なら聞かないようにした。1 か月だけの差（見込み 12,000 を、実際の 11,000 で
引いた）は、「引いた B に、まだの A 1,000 をまとめた」と記録の上で**まったく同じ形**なので、見分けられない。済みにすると、後の方では 1,000 円が引かれないまま
消える。前の方で起きるのは、1 回だけ「前に引いた記録があります」と出して聞くことなので、聞く方にした（レビュー側の再現テスト 24 件のうち、
この 2 件だけは合わせていない）。

**同じ原因を、そのあとで調べて見つけたもの**（A・D と同じ: 以前の版は値を書き換えるだけで、いまの版が変える前に書き留めることを残さない）。
値は、残高 200,000 円から始めた架空のデータで、「直す前」は `e826ef9` で実際に流した値

| 以前の版でしたこと | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 締め日を 31 日 → 20 日に変えた（12,000 はもう引いた） | 後半の 4,000 を、次の月にもう一度引く。来月末 184,000 | 188,000 |
| 締め日を 20 日 → 31 日に変えた（8,000 はもう引いた） | まだの 4,000 が、引いた請求に入って消える。来月末 192,000 | 188,000 |
| カードの一覧から外した（同じ 8,000 と 4,000） | 同じ。来月末 192,000 | 188,000 |
| 名前と締め日を変えた（12,000 はもう引いた） | 引いた 8,000 をもう一度聞く。来月末 176,000 | 188,000 |
| ローンを、カード払い → 口座に変えた（カードの請求で、もう引いた） | 口座の返済として、もう一度聞く。今月末 186,000 | 189,000 |

継ぎ足しで直さず、「変える前に戻して、いまの版の手順でやり直す」の 1 つにそろえた（`RenamesSince.redo`）。直している途中のコードでは、乱数の家計の
テストが、手計算では気付かなかった形をさらに見つけた（どれも直した。`e826ef9` の不具合ではない）:

- 2 枚を入れ替えてから 3 枚目を 1 枚にまとめると、締め日の違うカードの設定で計算して、請求が 1 件消えるか、もう一度聞く（69,140 円・54,970 円）
- 定期を 1 件だけ別のカードに移すと、カードの名前を変えていないように見えて、名前の変更をやり直さない
- 定期を別のカードに移してから、もとのカードを以前の版で引くと、移した定期が、聞かれないまま済みになる（3,220 円）
- デビットで引いた Amazon の注文を別のカードに付け替えると、使ったお金が残高に戻らない（15,310 円）

手計算は `older_card_names_test`（76 件。`e826ef9` では 52 件が失敗する）。性質のテストは `older_card_names_invariant_test`: 乱数の家計で、名前の変更・
まとめる・入れ替え・使い回し・締め日と引落日・支払い方・Amazon の付け替えと、そのあとの引き落としを、「以前の版でした」と「いまの版でした」で比べる。
1,200 世帯で流すと 2 世帯が違い、どちらも途中の名前・設定が残らないので決められない（テストに入れてあるのは 120 世帯）。

**2 回目の独立レビュー**（上の直しのあとのコードを、公開中の版の本物のコードで「処理しながら名前を変える・まとめる・移す」順番を変えて見てもらった。
9 件とも採用）。値は、残高 200,000 円から始めた架空のデータの［いまの残高・4 か月先の月末・確認待ち］。「直す前」は `e826ef9` で実際に流した値:

| 以前の版でしたこと（買い物はどれも 11 月） | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 1 デビットで 3,000 使ったカードの名前を変えて、いまの版と行き来する | 残高 199,000（**使った 3,000 が残高に戻る**） | 196,000（何回行き来しても同じ） |
| 2 ゴミ箱の明細を、名前を変えたあとで戻す | もう無いカードの明細になる | いまの名前の明細になる |
| 3 A を N に変えて 5,000 を引き、まだの B 7,000 をまとめる | 195,000・195,000・なし（**7,000 が消える**） | 195,000・188,000・7,000 |
| 4 A を C に変えて 12,000 を引き、D に変える | 188,000・176,000・12,000（もう一度聞く） | 188,000・188,000・なし |
| 5 クレジットの 5,000 とデビットの 3,000 を 1 枚にまとめる | 197,000・197,000・なし（**5,000 が消える**） | 別のカードのまま（いまの版ではまとめられない） |
| 6 引いた A を N に変えて「残高はそのまま」、まだの B 7,000 をまとめる | 195,000・195,000・なし（**7,000 が消える**） | 195,000・188,000・7,000（知らせて聞く） |
| 7 引いた A に、以前の版で足した B 9,000 をまとめる | 195,000・195,000・なし（**9,000 が消える**） | 195,000・186,000・9,000 |
| 8 分割の入った請求を引いてから、分割を別のカードに移す | 移した 1 回目をもう一度聞く | 残りの 2 回だけ |
| 9 引いた A を「前の A」に、新しい A を B に変える（変えた記録が上書きされる） | 188,000・176,000・12,000 | 同じ額で、「前に引いた記録があります」と知らせる |

印（どの請求を処理したか）に残っているのは、そのときの名前・月・引いた額だけなので、**ありえた中身を全部挙げて、引いた額と合うものを選ぶ**形にした
（`older_card_marks.dart`）。どちらとも言えない支払いは、済みにせず、知らせて聞く。

**そのあとの乱数・総当たりで見つけて直したもの**

| 起きていたこと | どの版の不具合か | 直す前 → 直したあと |
|---|---|---|
| 三井住友の確定 11,505（まだ）と、見込みで先に引いた Amazonマスター 4,401 をまとめると、**11,505 が消える** | **`e826ef9` にもあった**（以前の版は関係ない） | 195,599・195,599・なし → 195,599・184,094・11,505 |
| 三井住友の確定が来ている月に、まだの請求 703 のあるカードを Amazonマスターにまとめると、**703 が消える** | 同じ | 188,495・188,495・なし → 188,495・187,792・703 |
| 以前の版に B の確定が届いてから、A と B をまとめると、まだの A 5,000 が、確定に入っていたことになって**消える** | 同じ | 200,000・192,863・7,137 → 200,000・187,863・5,000 と 7,137 |
| 引いた A 9,000 を以前の版で 2 回払いに変えて、名前を変える・まとめる・移すと、1 回目をもう一度聞く | 同じ | 191,000・175,000・11,500 → 191,000・179,500・7,000 |
| 引いた Amazon の注文を、以前の版で A を引いたあとに A へ付け替えると、もう一度聞く | 直している途中のコードだけ | — |

- 1・2 行目は、まとめる操作を **2 枚の請求の状態（10 通りずつ）・並び・向き・カードの組の総当たり**にして見つけた。手で選んだ例と乱数では見つからなかった
  形なので、総当たりのままテストに入れた（`card_merge_matrix_test`。まとめても、残高・見込み・確認待ちの合計は変わらない）
- 1 行目の原因は「三井住友の確定に Amazonマスターの分が入っている」という見方を、先に引いてある Amazonマスターにも当てはめていたこと。
  2 行目は「2 件目を除くと、確定との差が半分より小さくなるときだけ、入っていない」という条件が、確定に余りが無い月（確定が 1 件目の中身以下）には
  けっして成り立たないこと。**1 件目だけで余りが無ければ、2 件目は入っていない**を足した。余りがあって言い切れないときの決まり（入っていることにする）は
  変えていない（途中で逆向きにしてみたが、`settled_marks_test` の既存の期待値の方が筋が通っていたので戻した）
- 名前から「デビット」が消えたカードは、以前の版と同じく、請求のあるカードとして扱う（1 回だけ請求で引く。使った分は残高に戻る）。デビットのままなら、
  カードの設定で「デビット」を選ぶと戻る。これは前回のレビューで許容された差なので変えていない

**乱数のデータの種類を広げて見つけたもの**（2026-12-27。それまでの乱数の家計は、どのカードにも買い物がたくさんあって、「中身が定期・ローンだけのカード」と
デビットの入れ替えがほとんど出てこなかった）。残高 200,000 円から始めた架空のデータの［いまの残高・4 か月先の月末・確認待ち］。
「直す前」は `e826ef9` で実際に流した値。手計算は全部 `older_card_sequence_test`:

| 以前の版でしたこと | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 2 枚のデビットで、同じ日に同じ 3,000 を使ってあり、1 枚にまとめた | 190,000・190,000・なし（**開くだけで残高が 3,000 減る**） | 193,000・193,000・なし |
| デビットの利用として以前の版が引いた銀行の確定 5,000 のあるカードの名前を変えた | 194,000・189,000・5,000（もう一度聞く） | 194,000・194,000・なし |
| クレジットの A を引いて、デビットと名前を入れ替えて、名前を変えた | 192,000・184,000・5,000（もう一度引く） | 192,000・192,000・なし |
| 中身が定期 5,100 だけの A を引き、定期を口座振替に移して、A の名前を変えた | 194,900・174,500・5,100 が 2 件（引いた回をもう一度聞く） | 194,900・174,500・5,100 が 1 件 |
| 中身が定期 7,300 だけの A を引き、デビットと入れ替えて、また名前を変えた | 192,700・160,500・7,300 が 2 件（引いた回をもう一度引く） | 189,700・167,800・なし |
| **いまの版でデビットにした A** の利用 3,000 を、以前の版が請求として聞き、引いてから N に変えた | 197,000・194,000・3,000（もう一度引く） | 197,000・197,000・なし |
| 同じく、デビットで払う定期 7,300 を、以前の版の請求で引いた | 192,700・170,800・なし（**次の回の 7,300 が消える**） | 192,700・163,500・7,300 |
| カード払いのローン 7,300 を口座払いに移し、残った分割 3,400 だけを引いて、分割も別のカードに移した | 196,600・153,800・3,400 と 7,300（引いた 3,400 をもう一度引く） | 196,600・157,200・7,300 |

- 直している途中のコードだけにあったもの（`e826ef9` には無い）: 名前を使い回したデビットの台帳の行が別のカードのものになって残高が減る（4,000〜47,752 円）・
  デビットとクレジットを 2 回入れ替えたデータが、まとめられない例外で**開けない**・口座払いに移した定期を「名前が空文字に変わった」と読む。どれも同じ
  乱数のテストで見つけ、手計算のテストにした
- 性質のテスト（`older_card_names_invariant_test`）にも、中身が定期・ローン・分割だけの家計を足した（600 世帯で違いは 0。入れてあるのは 120 世帯）

**3 回目の独立レビュー**（2026-12-27。上の直しのあとのコードを、いまの版・公開中の版の本物のコードの両方で動かして見てもらった）

| | 見つかったこと | 採否 |
|---|---|---|
| F1・F2 | 引かれ方の違うカード（デビットとクレジット）を以前の版でまとめて、合わせて引いた請求を、もう一度引く（11,500 → 200,000 のまま・7,000） | 採用（F1・F2 の一部は、直している途中のコードでの後退） |
| F3 | 以前の版で届いたメールの明細を、やり直すときに見ていない。引いた請求とまとめると、まだの 7,800 円が消える・引いた 9,600 円をもう一度聞く | 採用 |
| F4 | 15 日締めの A と月末締めの B を、B → A → 新しい名前、とまとめると、あとから足した 5,000 円が消える | 採用 |
| F5 | 締め日を変えたあと・まとめたあとの、どちらで足した買い物か | 不採用（以前の版は順番を記録しない。残る限界に書いた） |
| F6 | 月末締めに直して引いてから、15 日締めに変えた買い物 | 一部（決まらないので、知らせて聞く） |
| F7 | 続けて何度も名前を変えると、控えの名前の一覧が長くなる | 不採用（重さ: 低。上限に近づかない） |
| F8 | 途中だけの名前が、ほかのカードの名前と同じ | 不採用（途中の名前が残らない） |
| 参考 | **いまの版だけ**で: 引いた確定の額が中身と少し違うと、締め日を変えただけで、引いた 9,600 円をもう一度聞く・まだの 9,000 円が消える | 採用（`e826ef9` にもあった） |

**確定の額が中身と少しずれているとき**（同じ原因を調べて見つけたもの。**以前の版は関係なく、いまの版だけで起きる。どれも `e826ef9` にもあった**）。
残高 100,000 円から始めた架空のデータの［今月末・来月末・確認待ち］。手計算は `card_settings_change_test`:

| したこと | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 確定 12,563（9,600 ＋ 定期 3,000。37 円の割引）に入っていた定期を、別のカードに直した | 84,437・81,437・12,563 と 3,000（**もう一度引く**） | 87,437・84,437・12,563 |
| 確定 18,644（9,402 ＋ 9,205）の来ている A に、まだの B の定期 4,203 を移した | 81,356・77,153・18,644（**4,203 が消える**） | 77,153・72,950・18,644 と 4,203 |
| 確定 8,243（中身は 8,206）の来ている A を 15 日・20 日締めに変えた | 91,757・83,551・8,243（もう一度引く） | 91,757・87,055・8,243 |
| 引いた確定 10,359（9,600 ＋ 800）の A を 15 日・20 日締めに変えた | 89,641・80,041・なし（もう一度引く） | 89,641・89,641・なし |
| 中身の無い確定 7,900 を引いてから、締め日を月末に直した（まだの 38,610 がある） | 92,100・92,100・なし（**38,610 が消える**） | 92,100・53,490・なし |
| 15 日締めの A を一覧から外した（引いた確定 500 と、まだの 9,000 がある） | 99,500・99,500・なし（**9,000 が消える**） | 99,500・90,500・なし |
| 中身の無い確定 5,000 の来ている A と、まだの 7,800 のある B をまとめた（引いたあとでも・どちらの向きでも） | 95,000・95,000・5,000（**7,800 が消える**） | 87,200・87,200・7,800 と 5,000 |
| 確定 10,000（分かっている中身は 6,000）の来ている B と、まだの 3,000 のある A をまとめて、名前も変えた | 90,000・90,000・10,000（**3,000 が消える**） | 87,000・87,000・10,000 と 3,000 |
| 確定 461（502 円の定期。41 円の割引）の定期を、別のカードに直した | 99,037・98,535・502 と 461（もう一度引く） | 99,539・99,037・461 |

原因は 2 つ。①「中身がぴったり合うときだけ、確定で数えたとみなす」にしていた（数円の割引・手数料で合わなくなる）。②「少し近づくなら、確定に入って
いるとみなす」を、もう引いた確定・使っているカードどうしをまとめるときにも使っていた。基準を 1 つの表にそろえた（設計 §4）。最後の行を直しているときに、
**名前だけを変えても請求を計算し直していた**ことも見つけた（分けておいた、まだの支払いが確定に入って消える）。名前の変更では何も計算し直さないようにした。

**処理しながら版を行き来する乱数の物語**（3 回目のレビューの人が書いたもの。**公開中の版の本物のコード**で、買い物・定期・ローン・分割・確定・取り消し・
ゴミ箱・名前の変更・まとめる・移す・残高の入力を続けて行い、支払い 1 件ごとに、引いた・まだ、を帳簿と照らす。出る操作の割合を変えた 17 条件 × 300 件）。
「黙って間違い」＝知らせも出さずに、消える・もう一度聞く:

| 種（どれも 5,100 件） | `e826ef9` | いま |
|---|---|---|
| 16000 から（控えがある 4,800 件／控えが無い 300 件） | 764 件／50 件 | **7 件／20 件** |
| 18000 から | 806 件／59 件 | **10 件／31 件** |
| 20000 から | 784 件／39 件 | **8 件／19 件** |
| 22000 から | 827 件／51 件 | **4 件／21 件** |
| 24000 から（直し終えてから初めて使った種） | — | **3 件／19 件** |
| 26000 から（同） | — | **2 件／24 件** |
| 28000 から（6 回目の独立レビューの直しのあと。初めて使った種） | 714 件／42 件 | **5 件／24 件** |
| 30000 から（同） | 828 件／52 件 | **5 件／34 件** |

- 直している間は、1 組流して見つけたものを直し、**新しい種**で確かめ直すのを、違いが「記録に残っていないもの」だけになるまで繰り返した。見つけて直した形
  （［いまの残高・4 か月先の月末・確認待ち］。残高 200,000 円から。手計算は `older_card_sequence_test`）:

| 以前の版でしたこと | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 引いた B 5,000 と、以前の版で A に届いた 7,800 のお知らせ。まとめた | 195,000・195,000・なし（**7,800 が消える**） | 195,000・187,200・7,800 |
| 確定 10,400 が以前の版で届いて引いてから、締め日を 20 日にした | 189,600・180,000・なし（もう一度引く） | 189,600・189,600・なし |
| 確定 2,900 が届いてから、A のローン 12,000 を B に移した | 200,000・153,900・2,900 と 7,200（**1 回分の 12,000 が消える**） | 200,000・141,900・2,900 と 7,200 と 12,000 |
| 引いた確定 20,763 の中の 11,201 を以前の版で消し、A に 7,105 を足してまとめた | 179,237・179,237・なし（**7,105 が消える**） | 179,237・172,132・7,105 |
| 15,200 を引いてから、中の 11,100 を消し、まだの B 8,700 にまとめた | 184,800・172,000・12,800 | 184,800・176,100・8,700 |
| 口座払いのローン 9,000 を B に移して、B の 16,300 を引き、まだの A 10,000 とまとめた | 183,700・183,700・なし（**10,000 が消える**）／逆向きは 26,300 を聞く | 183,700・173,700・10,000（どちら向きも） |
| A に 6,600 と 7,600 を足して、A の確定 24,800 が届いてから、まだの B 6,400 とまとめた | 200,000・175,200・24,800（**6,400 が消える**） | 200,000・168,800・6,400 と 24,800 |
| 20 日締めの引いた A に 11/28 の 3,500 を足して、引いた B とまとめた | 179,100・179,100・なし（**3,500 が消える**） | 179,100・175,600・なし（1 月の請求） |
| まだ使っていないクレジットの A と、3,000 を使ったデビットの名前を入れ替え、「A」の名前をまた変えて 4,000 を使った | デビットがクレジットになる（使った分が残高に戻る） | 193,000・193,000・なし |
| 確定 8,200 が届いてから、その定期を口座払いに移して済ませ、ローン 8,100 を移してきた | 200,000・159,000・8,200 と 8,200 | 200,000・183,700・8,100 と 8,200 |

- 残っている違いは、1 件ずつ読んで分けた。**どれも、以前の版が残した記録からは決められない**（設計 §10-7）: 途中の姿が残らない動かし方・以前の版の請求の額に
  定期が入っていない・口座で済ませた回と同じ額の確定が届いた・もう一度聞かれた請求を「残高はそのまま」にしてから、前の引き落としを取り消した（以前の版の
  画面でも、済んだまま）。ほかに、テストの帳簿の方が以前の版の画面に合わせて数えているもの（締め日の違うカードをまとめたあとの、引く月）
- 自分で書いた 1,200 世帯の比べ方（いまの版と以前の版で同じ変更をする）では、違いは 2 世帯（どちらも、途中の設定・支払い方が残らないもの）。
  ⚠️ このテストは、途中まで、以前の版の書き出しに**いまの版の履歴を丸ごと写していた**（以前の版では変わらない、前の行の名前まで変わる）。引いた 1 行だけを
  足す形に直した。期待値は変えていない

**4 回目の独立レビュー**（2026-12-27。上の直しのあとのコードを、いまの版の操作・公開中の版の本物のコード・乱数で見てもらった）。残高 100,000 円から
始めた架空のデータの**1 年先の月末**（＝ 100,000 − 払う全部）。「直す前」は `e826ef9` で実際に流した値。手計算は `put_back_test`:

| | したこと | 直す前（`e826ef9`） | 正しい値＝直したあと | 採否 |
|---|---|---|---|---|
| ① | 口座払いの家賃 30,000 を、中身の分からない確定 7,900 の来ている A に**間違えて移して、すぐ戻した** | 92,100（**30,000 が消える**） | 62,100 | 採用 |
| ① | 同じく、定期 3,000 を、確定 15,000（分かる中身は 13,600）の A に移して、戻した（引いたあとでも・別のカードからでも） | 85,000（**3,000 が消える**） | 82,000 | 採用 |
| ② | 確定 15,000（中身 13,600）の A の締め日を 15 日 → 31 日 → 15 日と直して、戻した。1 月の請求に 1,500 がある | 83,500（合っている） | 83,500（直している途中のコードだけ 85,000） | 採用（途中のコードでの後退） |
| ③ | 確定 17,900（中身 11,000）の来ている A に、まだの家賃 20,000 を移した | 82,100（**20,000 が消える**） | 62,100 | 採用 |
| ③ | 三井住友の確定（余り 30）が来ている月に、まだの定期 3,000 を Amazonマスターに移した | 86,270（**3,000 が消える**） | 83,270 | 採用 |
| ④ | 確定 10,000（中身 5,000）の A に、まだの B 4,000 をまとめて、引落日・締め日・支払い方・名前のどれかを直した | 90,000（**4,000 が消える**） | 86,000 | 採用 |
| ⑤ | 三井住友と Amazonマスターの 1 通 10,300（中身 10,000）に入っていた定期 980 を、口座払いに直した | 88,720（もう一度引く） | 89,700 | 採用 |
| ⑥ | 31 日払いの 12 月分 10,300 が 1/4 に落ちたあとで、引落日を 4 日に直した（逆向きも） | 79,700（もう一度引く） | 89,700 | 採用 |
| T17 | 確定 17,900 の来ている A に、20,000 の定期を**新しく登録**した | 82,100 | 82,100 のまま | 不採用: 「銀行の引落確定が正本。確定済みの月は足さない」の決まりどおり（登録していなかっただけ、がふつう） |

原因は 1 つ。「確定に入っているかもしれないので、別には聞かない」と決めたことが、どこにも残っていなかった。あとから見ると「入っていると分かった」のと区別が
付かないので、ほかの所へ直したときに「もう済んだ」とみなして消えていた。**どの確定に入れてあったかを記録し**（`enteredRef`）、ほかの所へ直したら「まだ」に戻す・
同じ所へ戻したら同じように入れる、の 1 つの決まりにした。あわせて「確定の額に入りきらないものは、入っていない」を基準に足した（設計 §4 の表）。

**同じ原因の、ほかの形を探す**: 「間違えて直して、すぐ戻したら、金額は元どおり」という性質だけを確かめる乱数のテストを足した
（`round_trip_invariant_test`。乱数の家計ごとに、締め日・引落日・支払い方・名前・定期やローンのカードを、1 つずつ全部、直して戻す）。1 年先までの月末・残高・
確認待ちの日ごとの合計を比べる。**2,400 世帯のうち、元に戻らないのは `e826ef9` で 146 世帯（消える 25・もう一度聞く 118・確認待ちだけ違う 3）、
いまは 3 世帯**（どれも、もう一度聞く）。次の形を見つけて直した（どれも `e826ef9` にもあった。手計算は `put_back_test`）:

| 起きていたこと | 直す前（`e826ef9`） | 正しい値＝直したあと |
|---|---|---|
| 確定 17,000 の来ている C を三井住友に間違えて直して、戻す（見込みで引いた Amazonマスター 8,000 がある） | 83,000（**確定の 8,000 が、引いたことになったまま消える**） | 75,000 |
| 引いた B の確定 9,806（中身 6,207）と、まだの A の確定 28,980（中身 20,000）をまとめる。1 月の 13,607 がある | 61,214（**2 通の余りを足すと入りそうに見えて、13,607 が消える**） | 47,607 |
| 確定とは別にしておいた定期 3,000 を、B に直して、戻す | 90,000（**3,000 が消える**） | 87,000 |

**最後のコードで測り直した**（2026-12-28）: 上と同じ 2,400 世帯で 3 世帯、種を足した 5,400 世帯で 12 世帯。15 世帯とも三井住友と Amazonマスターの組がある
家計で、額がたまたま合ったもの・もともと入りきらない確定に入っていることにしていたもの（設計 §10-7）。14 世帯は、もう一度数える側。**1 世帯（種 21104）は、
まだの確定 19,735 円が見込みから消える**（先に引いた Amazonマスター 20,020 円とほぼ同じ額で、その確定を引いたことになる。`e826ef9` も同じ）。
初めて使う 2,400 世帯（19200〜21599）では、`e826ef9` の 133 世帯が 5 世帯になった。9 世帯（種 2400〜4799・19200〜21599）を `e826ef9` でも流すと、4 世帯は
`e826ef9` では元に戻っていたもの（入りきらない Amazonマスターの分を、直して戻すと別に聞くようになった。確認待ち・見込みに見える側）。

**5 回目の独立レビュー**（2026-12-27。4 回目の直しのあとのコードを、**いくつか間違えて直してから、順番をまぜて全部戻す**形で見てもらった）。値は 1 年先の
月末。手計算は `put_back_combined_test`（29 件。`e826ef9` では 22 件が失敗する）:

| | したこと | `e826ef9` | 正しい値＝直したあと | 採否 |
|---|---|---|---|---|
| ① | 三井住友の確定 9,000（中身は分からない）の月に、家賃 11,000 を Amazonマスターに直した | 91,000（**11,000 が消える**） | 80,000 | 採用（4 回目の直しだけでは、戻したときに消えた） |
| ② | クレジットだったデビットのカードの締め日・名前を変えた（デビットで払う家賃 30,000 がある） | 9,100（合っている） | 9,100 | 採用（途中のコードでの後退: 前の確定に入っていたことになって消えた） |
| ③ | 確定 6,900（中身 5,000）の A に定期 6,000 を直して戻し、引落日・締め日・支払い方のどれかを変えて、また A に直した | 93,100（**6,000 が消える**） | 87,100 | 採用 |
| ④ | 引いた三井住友の確定（Amazonマスターの分も入っている）の月に、家賃・Amazonマスターの支払い方・締め日を直して、順に戻した | 合っている | 同じ | 採用（途中のコードでの後退: もう一度引いた） |
| ⑤ | 確定のメールがない間に、三井住友をクレジットに直し、Amazonマスターを引いて取り消し、戻した | 合っている | 74,700 | 採用（同じ） |
| ⑥ | B の確定 2,200 に家賃 30,000 を直して戻し、B を A（確定 11,700）にまとめて、家賃を A に直した | 86,100（**30,000 が消える**） | 56,100 | 採用 |
| ⑦ | Amazonマスターをデビットに、締め日を 15 日に直して、両方戻した | 65,500（もう一度引く） | 73,000 | 採用 |
| ⑧ | 引いてある 3,100 のカードを Amazonマスターに直して、戻した | 81,400（**確定の 3,100 が消える**） | 78,300 | 採用 |
| ⑨ | 締め日を間違えたまま請求を引いて、締め日を戻してから、取り消した | 合計は合っている。引く日が 1 か月遅い | 同じ | 不採用: 「取り消した請求は、引いた額のまま、もう一度出る」の決まりとぶつかる（消えない・二重に引かない。設計 §10-7） |

①・④ の元は 1 つ。「記録が 1 つでもある確定は、中身が全部分かっている」とみなしていた。**いまの中身が全部記録されているか、記録の合計が確定の額と合うときだけ**
そう読む（`CardBills._isRecorded`）。

**レビューの人の乱数のテストを、直したコードで流し直して**、もう 2 つ見つけた（どちらも `e826ef9` にもある）。約 32,000 世帯（初めて使う種を含む）で、
金額が違うのは 4 世帯になった（下）:

| 起きていたこと | `e826ef9` | 正しい値＝直したあと |
|---|---|---|
| 引いた請求 31,000 のカードを Amazonマスターに直してから、引いたのを取り消した（三井住友の確定は 5,700） | 94,300（**31,000 が消える**） | 63,300 |
| 三井住友のカード 2 枚の確定 8,500・8,000 が来ている月に、C（定期 6,000）を Amazonマスターに直した | 83,500（**2 通の余りを足すと入りそうに見えて、6,000 が消える**） | 77,500 |

- 残る 4 世帯: 2 世帯は「元に戻す」を何回も・ほかの操作をはさんで使ったもの（画面では、最後の 1 回を 8 秒の間だけ。支払い方の変更には出さない）。1 世帯は、間違えて
  直している間に、買い物の額が確定の余りとちょうど同じ 700 円になったもの。1 世帯は、確定と買い物のメールが 2 通とも消えている間に引いて、締め日を間違えて直し、
  取り消したもの（1 月にもう一度聞く側。消えない）
- ほかに 17 世帯は、合計は同じで、引く日だけが違う（⑨ と同じ）

**6 回目の独立レビュー**（2026-12-27。5 回目の直しのあとのコードを、**三井住友のカードが 2 枚・Amazonマスターの請求が 2 件ある月**と、支払い方の行き来を中心に見てもらった）。
6 つは途中のコードでの後退、5 つは前からあったもの。全部、手で計算した値で再現して、採用した。値は 1 年先の月末。手計算は `amazon_in_smbc_test`:

| | したこと | `e826ef9` | 正しい値＝直したあと |
|---|---|---|---|
| R1 | 三井住友 2 枚の確定 14,000・8,500 の月に、C の 2,100 を Amazonマスターに直した（別に聞く）。そのあと、締め日を直して戻す・名前を変える・メールが消えて戻る | 合っている（途中のコードでは **2,100 が消えた**） | 75,400 |
| R2 | 片方の確定を引いてから、動画 3,400 を Amazonマスターに間違えて直して戻した | 合っている（同じく **3,400 が消えた**） | 78,100 |
| R3 | 確定 3,900 の A に動画 5,200 を移し、A をプリペイドにして締め日を変え、クレジットに戻した | 96,100（**5,200 が消える**） | 90,900 |
| R4 | 三井住友の確定 19,000 の月に、動画 5,400 を Amazonマスターに直し、Amazonマスターをプリペイドにして戻した | 81,000（**5,400 が消える**） | 75,600 |
| R5 | 引いた 2 件目の家賃 4,100 があるとき、Amazonマスターの別の買い物をゴミ箱に入れて戻した | 72,800（**4,100 が消える**） | 68,700 |
| R6 | 買い物と返金で 0 円になった請求と、まだの動画 5,000 が、同じ月の Amazonマスターにある | 84,000（**5,000 が消える**） | 79,000 |
| L1 | 引いた請求 31,000 のカードを Amazonマスターに**まとめて**から、引いたのを取り消した | 91,600（**31,000 が消える**） | 60,600 |
| L2 | 引いた請求 8,000 のカードを、三井住友の確定 5,700 の月に、Amazonマスターに直した | 92,000（**確定の 5,700 が消える**） | 86,300 |
| L3 | 三井住友（確定 19,800 には Amazonマスターの 4,100 も入っている）と C（5,700）をまとめた | 80,200（**5,700 が消える**） | 74,500 |
| L4 | 確定 26,500 のカードをデビットに直し、家賃 24,000 を移して、クレジットに戻した | 73,500（**24,000 が消える**） | 49,500 |
| L5 | 引いた C を Amazonマスターに直してから、三井住友の買い物のメールが消えて戻った | 82,400（**2,200 が消える**） | 80,200 |

**共通の原因**: 「Amazonマスターの請求が、三井住友のどの確定に入っているか」を、操作のたびに、その時の額から決め直していた。途中で中身が 1 件減る・確定が 1 通増えるだけで答えが変わり、
そのまま保存されていた。1 件ずつの条件を足すのをやめて、**どの 1 通に入っているかを 1 か所で決め（`CardBill.coveredBy`）、入っていないと決めたものは書いておき、
2 度と見直さない**形にした（`apartRef`。設計 §4）。

直したあとで、レビューの人の総当たり 4,928 通り（`e826ef9` 後の途中のコードでは 124〜132 通りが失敗）は**失敗 0**。レビューの人の乱数（金額が全部決まる形の物語）を、
初めて使う種で流して、さらに 5 つ見つけて直した（1 枚の確定に充てた分を、もう 1 枚の確定からも外す・確定が 2 通あってどちらに入っているか分からないときの余り・
もう 1 枚の締め日を直して戻す・Amazonマスターから三井住友へ移した支払いを 2 回数える・支払い方を三井住友に間違えて直して戻す）。

そのあと、**足した条件を 1 つずつ外して、手計算のテストが落ちるか**を確かめた（落ちない条件は、要らないか、テストが足りない）。足りなかった手計算を足したら、`e826ef9` にもあった
誤りが、さらに 2 つ見つかったので直した:

| したこと | 直す前（`e826ef9` も同じ形） | 正しい値＝直したあと |
|---|---|---|
| 三井住友の確定 34,800（中身 30,000）の月に、動画 3,000 を Amazonマスターに直し、家賃 4,500 の C を Amazonマスターに直した（別に聞く）。そのあと動画を口座振替に戻した | 62,200（**聞いていた家賃 4,500 が消える**） | 57,700 |
| 三井 10,000・Amazonマスター 3,000 を見込みで引き、定期 4,000 を三井に直した（別に聞く）。そのあとで確定 17,000 が届いた | 80,000（**引いた Amazonマスターの 3,000 をもう一度引く**） | 83,000 |

残った乱数の失敗は、全部読んで 2 つに分けた（設計 §10-7）: 間違えて直している間の額が、確定の余りとたまたま合う／間違えて直している間に、もう一度聞かれた請求で「引く」を押した。

**7 回目の独立レビュー**（2026-12-27。6 回目の直しのあとのコードを、**片方だけ引いてある・引いたあとで動かした・三井住友が 2〜3 枚**の月を中心に、乱数 8 万世帯と手計算で見てもらった）。
指摘 13 件のうち 12 件を採用した。値は 1 年先の月末。手計算は `amazon_drawn_test`:

| | したこと | `e826ef9` | 正しい値＝直したあと |
|---|---|---|---|
| A1 | 引いた Amazonマスターの動画 3,000 を口座振替に直してから、C の 2,000 を Amazonマスターに直した | 合っている（途中のコードでは **2,000 が消えた**） | 81,000 |
| A2・A3 | 確定で済ませたあと、支払い方を間違えて直して戻す（2 回・そのあとでまとめる） | 合っている（同じく **10,000 が消える／4,000 をもう一度聞く**） | 86,000 |
| A4 | 両方引いて、間違えて直して戻してから、Amazonマスターの方を取り消した | 合っている（同じく **4,000 をもう一度聞く**） | 86,000 |
| A5 | C を Amazonマスターに間違えている間に、三井住友 2 枚の確定が 2 通届いた | 79,000（**6,000 が消える**） | 73,000 |
| B1・B2 | A1 と同じで、引いたのが動画だけ・三井の側 | 91,000・86,000（**4,000〜5,000 が消える**） | 87,000・81,000 |
| B3 | カードをプリペイドに間違えている間に、家賃 5,000 をそのカードに直した | 90,000（**5,000 が消える**） | 85,000 |
| B4 | 別に引いた C を Amazonマスターに直してから取り消した。三井住友のもう 1 枚の確定が届いた | 81,000（**7,000 が消える**） | 74,000 |
| B5 | 見込みを取り消したあとで、額の合っている確定の月に、家賃 7,000 を移した | 82,000（**7,000 が消える**） | 75,000 |
| B6・B7 | 三井住友の分だけ引いてある確定 14,000 の月に、Amazonマスターの支払い方を直した（取り消した・まとめた） | 82,000（**4,000 をもう一度聞く**） | 86,000 |
| B8 | 額の分からない余り 1,900 のある確定から、家賃 5,000 を Amazonマスターに動かすと、別に聞く | 同じ | **採用しない**: 余りが何の分か分からない。黙って済みにせず聞く方が、決めごと（分からなければ聞く）に合う |

**共通の原因**は 3 つ。① 引いた請求から動かした支払いの分が、確定の「余り」に見えていた ② 確定に充てたとき書いた記録（`rowPayments`）を、支払い方を戻すたびに
書き直し、本物の記録まで消していた ③ 片方だけ引いてある確定に、残りが何の分かを書いていなかった。直したところは設計 §4・§9。

そのあと、レビューの人の乱数を、直すたびに初めて使う種で流し、同じ原因の別の形をさらに見つけて直した（どれも手計算を足した。値は 1 年先の月末）:

| したこと | 直す前 | 正しい値＝直したあと |
|---|---|---|
| 引いた三井の動画を口座振替に直した。そのあと来た確定 4,000 は Amazonマスターの分だけ。動画を三井に戻す（`e826ef9` にもある）・カードをまとめる・締め日を直す | 97,000（**4,000 が消える**） | 93,000 |
| 三井住友が 3 枚で、確定が順に 3 通届いた | 85,000（**4,000 をもう一度聞く**） | 89,000 |
| 確定の来ている C を Amazonマスターにまとめてから、三井の確定が届いた（`e826ef9` にもある） | 77,000（**4,000 をもう一度聞く**） | 81,000 |
| 見込みと確定で全部引いたあとで、支払い方を本当に直した（`e826ef9` にもある） | 82,000（**4,000 をもう一度聞く**） | 86,000 |
| 2 枚とも引いて、まとめてから、片方だけ取り消した（`e826ef9` にもある） | 76,000（**10,000 をもう一度引く**） | 86,000 |
| プリペイドで払っていた定期・Amazon の注文を、引いたカードに直した（`e826ef9` にもある） | 90,000（**3,000 が消える**） | 87,000 |
| 全部引いた確定 7,000 の Amazonマスターの分 4,000 を、もう 1 枚の三井にまとめてから、C 2,000 が Amazonマスターだったと直した（`e826ef9` にもある） | 93,000（**2,000 が消える**） | 91,000 |
| 2 枚とも引いてまとめ、確定が届いてから、片方の動画を別のカードに移して、もう片方を取り消した（`e826ef9` にもある） | 84,000（**3,000 を 2 回聞く**） | 87,000 |
| 引いた三井の動画を口座振替に直し、Amazonマスターの分だけの確定が届いたあとで、引いたのを取り消した（途中のコードだけ） | 90,000（**3,000 が消える**） | 87,000 |
| 引いた請求から動画 6,000 と音楽 3,000 を別々に動かし、動画だけの確定 6,000 が間に届いた。引いたのを取り消した（`e826ef9` にもある） | 94,000（**3,000 が消える**） | 91,000 |
| 確定の来ている C を Amazonマスターにまとめた・Amazonマスターの種類に直した。そのカードの家賃 10,000 は、三井の確定 10,000 に入っている（`e826ef9` にもある） | 73,000（**10,000 を 2 回聞く**） | 83,000 |
| 確定が 1 か月に 2 通ある三井（1 通目は引いた）から、別の 1 件にしてあった家賃を口座振替に戻した（途中のコードだけ） | 97,000（**2 通目の 8,000 が消える**） | 89,000 |
| 三井の請求が 3 件ある月に、あとから足した本 2,000 は確定に入っていない（`e826ef9` にもある） | 79,000（**2,000 と、まだの 5,000 が消える**） | 72,000 |
| 確定の来ている Amazonマスターの 2 件目 6,000 と、余りのある三井の確定（途中のコードだけ） | 60,800（**6,000 が紛れる**） | 63,500 |
| 見込みで引いた三井の確定が、なくなって戻った（途中のコードだけ） | 83,000（**2,000 が消える**） | 81,000 |
| 中身を動かして取り消したあとで、デビットのカードを Amazonマスターに直した（途中のコードだけ） | 85,000（**使った 2,000 が消える**） | 83,000 |
| ほかのカードの確定には入っていないので別にしてあった Amazonマスターの分が、もう 1 通の三井の確定に入っている（途中のコードだけ） | 76,000（**1,500 を 2 回聞く**） | 77,500 |
| 全部引いた確定に入っている家賃と同じカードへ、別のカードをまとめた（途中のコードだけ） | 81,000（**2,000 が消える**） | 79,000 |
| まとめたあとで確定のメールがなくなって戻り、支払い方を間違えて戻した（途中のコードだけ） | 73,000（**10,000 をもう一度聞く**） | 83,000 |

最後のコードを、まだ使っていない種 27,024 世帯（1 か月に 8〜12 回続けて操作する）で流した結果: 合わないもの 8 件（消える 3 件・もう一度聞く 5 件）。
8 件とも、同じ手順を `e826ef9` で流すと同じ値になる（**`e826ef9` より悪くなったものは 0 件**）。同じ種で比べると、操作の多い 5,519 世帯で **101 件 → 1 件**、ふつうの 8,000 世帯で
**17 件 → 2 件**。

残したもの（消えるのではなく確認待ちに見えるか、決めごとどおりの動き。設計 §10-7）:
- 支払い方を何度も本当に直した・同じカードの確定が 1 か月に 2 通ある・明細がなくなっている間に確定が届いた、が重なった形
- **確定の来た（引いた）カードをまとめたあとで、まとめ先にもう 1 通の確定が届いた**（C の確定 15,000 → C を三井にまとめる → 三井の確定 3,000＝Amazonマスターの
  分だけ）: 2 通目の確定と、その中身の見込みの両方を聞く。2 通目が何の分かを額で決めると、訂正の確定（額の違う 2 通目）で、メールがなくなって戻ると金額が
  変わった（`mail_loss_invariant_test`）ので、聞く側に残した
- **締め日を間違えている間に、別のカードをまとめた**（`e826ef9` にもある）: 間違った締め日では中身がほかの月にあり、確定の全額が「余り」に見えるので、まとめた
  カードのまだの分（3,204 円など）が「入っているかもしれない」になる。締め日を戻しても、そのまま（**消える側**）。設定を変えるたびに決め直すようにすると、
  「間違えて直して戻したら元どおり」が 2,400 件中 4 件 → 44 件で崩れたので、取り下げた
- 引いた動画 7,000 を口座振替に直し、確定 2,000（残りの分だけ）が届いてから戻して、引いたのを取り消した: 確定の 2,000 だけを引く。銀行の確定が正本なので、
  確定に入っていなかった支払いを同じカードへ戻しても、その月には足さない。一度は聞くように直したが、**引いて取り消しただけで、引く前と変わる**形が出た
  （`mail_loss_invariant_test`）ので、取り下げた

**修正前後の比較**（独立レビューの人が書いた乱数のテストを広げたもの。公開中の版の**本物のコード**で操作し、正しい値と比べる。どちらの版にも同じデータ）

| | 比べ方 | `e826ef9` | いま |
|---|---|---|---|
| 控えがある（更新したあとで、以前の版の端末・タブが書き戻した）17 条件・5,300 件 | いまの版だけで同じ操作をしたとき | 一致 2,800 件（静かに消える 137・もう一度聞く 2,216・ほか 147） | **一致 5,268 件**（静かに消える 4・もう一度聞く 6・知らせて聞く 21・ほか 1） |
| 同じく、中身が定期・ローン・分割だけのカード 5 条件・3,500 件 | 同じ | 一致 993 件（消える 224・もう一度聞く 2,195・ほか 88） | **一致 3,462 件**（消える 10・もう一度聞く 15・知らせて聞く 1・ほか 10・比べられない 2） |
| 同じく、デビットのカードを含む 4 条件・1,600 件 | 同じ | 一致 227 件（消える 132・もう一度聞く 1,003・ほか 238） | **一致 1,535 件**（消える 1・もう一度聞く 24・知らせて聞く 23・ほか 17） |
| 控えが無い（以前の版だけで使ってきたデータを開く）: 名前の変更・まとめる・締め日・買い物の追加と、処理 3 条件・2,400 件 | 1 件ごとに、本当に引いたか | 一致 1,609 件 | **一致 2,398 件・知らせて聞く 2 件**・静かに間違う 0 件 |
| 同じく、処理の取り消し・800 件 | 同じ | 584 件 | 795 件・静かに間違う 5 件 |
| 同じく、名前の入れ替え・使い回しを何度も・1,600 件 | 同じ | 976 件 | 1,415 件・知らせて聞く 150 件・静かに間違う 35 件 |
| 以前の版で、新しいカードも作る 6 条件・3,000 件 | 同じ | — | 2,907 件・知らせて聞く 91 件・静かに間違う 2 件 |

- 「一致」しない残りは 1 件ずつ読んで分けた。以前の版が**順番・途中の姿を記録していない**ので決められないもの（まとめたのと、分割への変換・注文の付け替えの
  どちらが先か／定期を A → B → A と戻した／名前を何度も入れ替えた）が、ほとんど（設計 §10-7）
- 控えがある 5,300 件の「知らせて聞く」21 件は、デビットを含む条件 14 件・三井住友の請求を「残高はそのまま」にした条件 5 件・以前の版で残高を入力した
  条件 2 件。引いた額だけでは決まらないので、推測で済みにしない
- 取り消しの 5 件: 以前の版で、もう一度聞かれた請求を「残高はそのまま」にしてから、前の引き落としの方を取り消した。以前の版の画面でも、済んだまま
- 入れ替え・使い回しの 35 件: 途中の名前が残っていない。引いた額がぴったり合うものは知らせ、合わないものは推測しない

### 10-9 GPT の第 5 回レビュー R1〜R4（2026-12-28）
対象は `4310bd6`。判定は「公開保留」。独自のテスト 128 件のうち 26 件が一致しなかった。直す前のコードで 128 件をそのまま流し、同じ 26 件が同じ値で失敗することを
確かめてから直した。設計・採否・共通の原因は `docs/bill-and-debit-design.md` の 10-9。

**採否と、直す前・直したあと**（架空のデータ。［いまの残高・今月末の見込み・確認待ち］。4 つとも採用）

| | 起きていたこと | 直す前（`4310bd6`） | 正しい値＝直したあと |
|---|---|---|---|
| R1 公開中の版で、別のバックアップに入れ替えた | 前の家計の明細・デビットの利用がよみがえる | 97,000・91,000 | 100,000・94,000・6,000（入れ替えた中身だけ） |
| R2 引いた額に入っていない定期のあるカードをまとめる | 定期が、何も言わずに済んだことになる | 定期の分だけ見込みが多い | 知らせて聞く |
| R3 「残高はそのまま」→ その明細を消す → もう 1 枚をまとめる | もう 1 枚のまだの請求が済んだことになる | まだの分だけ見込みが多い | 知らせて聞く |
| R4 確定 40,000 のうち 30,000 を引いた記録が、`{}`・−3,000・90,000 | そのまま取り込む | 70,000・70,000（`{}`・90,000）／70,000・27,000・43,000 | 入れ替える前に断る（いまの中身は変わらない） |

**同じ原因の調査**
- 総当たり 2,016 件（中身の種類 × 処理の仕方 × 消したか × まとめる向き × 控えの有無。`older_unproven_test`）: `4310bd6` では 649 件が失敗し、直したあとは 0 件。
  定期・分割・ローン・頭金・Amazon・銀行の確定のどれでも、R2・R3 と同じことが起きていた。控えがあるときも、中身を消してからまとめると起きていた
- いまの版だけで処理して・消して・まとめる 1,008 件（同じ組。同じテストに入れた）は、残高・見込み・確認待ちの合計が 1 件も変わらない（処理済みとまだを、別の請求のまま持つため）
- デビット: まとめると引かれ方が変わるので、総当たりには入れていない。公開中の版の本物のコードでの乱数 4 条件 1,600 件と、別の乱数 1,600 世帯で確かめた（下の表）

**GPT の独自テスト 128 件**は `test/gpt5/` に入れた。入力も期待値も元のまま（読むファイルの場所だけ直した）で、128 件とも通る。H5（見込みより大きい確定）は
GPT も「いまの仕様の観察」としているので、動きは変えていない。差額を確かめる機能は、別の仕様変更として `docs/bill-difference-proposal.md` に案だけを書いた。

**期待値を変えたテスト**: こちらで書いた 6 件（値と理由は設計 10-9 の表）。1 件は `backup_values_test` で、空の `rowPayments` を受け付けていた（どの版も書かない値。R4 と両立しない）。
`older_card_names_test` の 5 件は、どれも「額で説明できない残りを、何も言わずに済みにしていた」もので、
変えたあとは知らせて聞く。GPT のテストの期待値は変えていない。

**足した画面**: 使わなかった控えがあるときだけ、ホームの上に「使わずに取ってある記録があります」を出す。戻したときの残高・月末の見込みを見せてから選んでもらう。
控えを黙って捨てると、本当に続きだったときに、以前の版が消した記録が戻せなくなるため。

**修正前後の比較**（10-8 と同じ乱数・同じ種。公開中の版の本物のコードで操作）

| データ | `4310bd6` | いま（`901ef88`） |
|---|---|---|
| 控えがある 17 条件・5,300 件 | 一致 5,268・知らせて聞く 21・消える 4・もう一度聞く 6・ほか 1 | 同じ |
| 控えが無い 3 条件・2,400 件 | 一致 2,398・知らせて聞く 2 | 同じ |
| 処理の取り消し・800 件 | 一致 795・静かに間違う 5 | 同じ |
| 名前の入れ替え・使い回し・1,600 件 | 一致 1,415・知らせて聞く 150・静かに間違う 35 | 同じ |
| 定期・ローンだけのカード 5 条件・3,500 件 | 一致 3,462・消える 10・もう一度聞く 15・知らせて聞く 1・ほか 10・飛ばした 2 | 同じ |
| デビットを含む 4 条件・1,600 件 | 一致 1,535・消える 1・もう一度聞く 24・知らせて聞く 23・ほか 17 | 同じ |
| 新しいカードも作る 6 条件・3,000 件 | 一致 2,907・知らせて聞く 91・静かに間違う 2 | 同じ |

- 件数はどの条件でも変わらない＝**正しく戻せていた記録が、今回の修正で聞き直しに変わったものは見つからなかった**。この乱数は R1〜R4 の形（別のバックアップへの
  入れ替え・処理したあとで中身を消す・引いた額に入っていない定期）をほとんど作らないので、直ったことの根拠は、上の総当たりと GPT のテストの方
- ⚠️ 1 回目の突き合わせは、写しの作り方の誤りで **古いコード（`4310bd6`）を比べていた**ので捨てた。写しがコミットと同じかを流す前と後に確かめるようにしてやり直し、
  コンパイル済みのファイルに新しいコードが入っていることも見た
- 「静かに間違う・消える・もう一度聞く」は、`4310bd6` から残っている限界（10-8 に内訳）。今回は減らしていない
- 新旧の版を行き来する乱数（取り込み・ファイル・ドライブ・メールの取得を挟む 4 種類 800 世帯）は、合わないもの 0。デビットの乱数 1,600 世帯は、黙って間違うもの 2
  （種 41283・41366。`4310bd6` でも同じ値。以前の版の中で名前を入れ替えた形）
- 本物の公開中の版が書いた端末の保存（別のバックアップに入れ替えたあと）を、Web ビルドしたいまの版の Chromium で開いた: 残高 100,000・月末 94,000。ホームに
  「使わずに取ってある記録があります」が出て、戻したときの金額（97,000・91,000）を見せてから聞く。画面のエラー 0

**全テスト**: 3,782 件（UTC と `TZ=Asia/Tokyo` の両方）。最後のコミットでの結果は PR の本文。

**残っているもの**（設計 10-7 に足した）
- 控えが無く、「残高はそのまま」にしたあとで名前を変えた・まとめた請求は、済んでいても、もう一度聞く（知らせは付く。「残高はそのまま」を押せば終わり）
- 更新する前から開いていたタブで手入力・定期などを**消した**あとにいまの版で開くと、続きと確かめられないので、控えを使わずに本人に聞く
- 取っておく控えは、その端末の中に 1 つだけ。ブラウザのデータを消すとなくなる

### 10-10（2026-12-28）GPT 第 6 回レビュー（1441509）

F1〜F6 を直した（`docs/bill-and-debit-design.md` §10-10）。差額の確認は、別のコミットで作った（下の 10-11）。

### 10-11（2026-12-28）確定との差額

本人の決定 4 点と、GPT 第 6 回レビューの追加条件 4 点に沿って作った。動き・作り・採らなかった案は `docs/bill-difference-proposal.md`。書き出しの形式は 7。

**作り方を、はじめの案から変えた**: 案は「差額 ＝ 確定の合計 − 引いた額」を請求の ID ごとに別に計算して、予想に行を 1 種類足すものだった。それだと、取り消し・統合・
メールの消失・同じ月の 2 通を、もう一度作ることになる。見込みで引いた額を、届いた確定に「何円分」と書く（いまある `rowPayments`）だけにして、残りは
「一部を処理した確定」として同じ道を通した。予想・確認待ち・カレンダーの計算には、「残高に入っているか分からない差額は、見込みに入れない」の 1 か所だけを足した。

**作っている途中で、乱数のテストが見つけて直したもの**（どれもコミットの前）
- 支払い方を直して戻す途中で、別の請求を引いた額を、前からある確定に充てていた → 明細が変わっていないときは、決め直さない
- 確定がなくなっている間に、代わりの確定が届いて、あとで元の確定も戻ると、引いた 10,000 円を両方に充てていた → 戻った方から外す
- 残高の入力と引いた時刻が同じだと、「残高に入っていない」としていた → どちらが先か分からないので、分からない差額として聞く

**独立レビュー（別の作業者。`39bc9a5` を対象）の指摘 8 件は、全部採用した。** 原因は 1 つで、「届いた確定にだけ充てて、変わった分を継ぎ足す」作りだった。
1 件ずつ条件を足さず、**いつも、いまある確定・引いた履歴・残高に戻した額から決め直す**形に書き直した（`difference_notes.dart` の `_Matching`。`_dropDoubled` は無くした）。

| 指摘 | 直す前 |
|---|---|
| 1 確定がなくなっている間に見込みを引く・残りを引く・取り消す → 確定が戻る | 差が消える・二重に聞く |
| 2 差額まで引いた確定を消して、別の確定が届く | 差額で引いた分を、もう一度聞く |
| 3 多く引いた分を戻したあとで確定が替わる・2 通目が届き、戻した行を取り消す | 戻した額だけずれる |
| 4 戻した行・もとの引き落としを、公開中の版の履歴から取り消す | 戻した額が見込みから消える |
| 5 違う額で引いたあとの、確定の訂正 | 引いた額ではなく見込みの額と比べる |
| 6 払い戻しの確定が、あとから届く | 払い戻しの分を引かない |
| 7 「そのまま」と答えたあとで確定が替わり、前の確定も戻る | 「そのまま」の額だけ合わない |
| 8 以前の版でゴミ箱に入れてあった確定を戻す | 新しく届いた確定として聞く |

「GPT の R1〜R4 と同じ形の見落とし」（`gpt_methods_test` の T10: 確定の来ている請求の見込みを取り消すと、残高に入っているか分からない扱いになって見込みから消える）も
見つかり、`reopened` を足して直した。

**書き直したあとで、乱数のテストを広げて見つけたもの**（操作に「確定がなくなったままほかの操作をする」「消して別の確定が届く」を足した）
- 三井住友の確定 13,500 円をそのまま引き、消して別の確定が届くと、引いた額を三井住友と Amazonマスターの両方で数えていた（「多く引いた 12,000」と出た）
- 引いた額と見込みが違うとき、代わりの確定に見込みの額で充てていた（数百円ずれる）
- 確定がなくなっている間に、もう片方（Amazonマスター）も引くと、多く引いた分が出なかった
- 「残高に入っている」分と本当に引いた分があると、なくなって戻っただけで、残りの額が数十円変わった
- 引いたあとで別のカードに直した支払いを、直した先のカードの確定が届いたときに、もう一度聞いていた（差額の機能の前からあった）
- 残りだけを引いてある確定を消して、代わりの確定が届くと、全額を聞いていた（「まとめて引く」で二重に引く。差額の機能の前からあった）
- 消した確定で引いた分の一部を残高に戻してあるのに、引いた方だけを取り消せた（戻した分だけ残高が多くなる）
- 戻したあとで消した確定がゴミ箱にあるまま、戻した行を取り消すと、保存の確かめ（戻せない値は断る）に当たって取り消せなかった

**もとからあった不具合 2 件（別のコミット）**。どちらも、三井住友の確定がなくなっている間に、三井住友・Amazonマスターの見込みを引いたとき（`1441509`・`c9fe578` でも同じ）
- 2 通目の確定も届いてから 1 通目が戻ると、引いた 19,361 円を 2 通の両方に充てて、その額が見込みから消えていた。行き先の書いてある確定に充てた額を見ていなかった
  （`CardBills._settleLateRows`）
- Amazonマスターを引く → 確定が届いてなくなる → 三井住友を引く → 確定が戻る、で、三井住友の分をもう一度聞いていた（`row_changes.dart` の `_payAgain`。逆の順では
  正しかった）

**乱数で残った形**: まとめた 2 枚の片方だけを取り消したとき（設計 §7 の限界。多く聞く向き）。最後のコミットで流した件数と結果は PR の本文。

**機能を全部の確定で有効にして流した結果**（ふだんのテストの確定は、導入の日より前）: 期待値と違うのは 4 件。どれも、差額を聞くようになったことによる
（テストの期待値は変えていない。導入の前の確定なので、本物の設定では今までどおり）
- `amazon_drawn_test`「確定の来ているカードの 2 件目は…」: 確定 28,700 に対して 20,000 を引いてある → 差額 8,700 を聞く
- `partly_paid_bills_test`「ほかの確定がなくなっている間に混ざった支払いで…」: 確定 2,000 に対して 1,500 → 差額 500 を聞く
- `row_identity_test`「同じ月に確定が 2 通届いたら…」: 差額 500 を聞く
- `settled_payments_test`「2 枚分とは言えない額なら…」: 差額 2,000 と、まだの 1,000 を別に聞く

**使用量**: 本人の許可（2026-12-28）で、週間 80% の停止ラインをこの回だけ外した。

### 10-12（2027-01-01）GPT 第 7 回レビュー（2552369）

指摘 5 件は、**全部採用した**。GPT の独自テスト（`test/gpt7/`・前の回までの分は `test/gpt4`〜`gpt6`）を、直す前にそのまま流して、報告と同じ 46 件の失敗を確かめてから直した。
GPT のテストの期待値は 1 つも変えていない。GPT 自身が「前提が間違っていた」と対象から外した 5 件は、理由を書いてスキップにしてある（`test/gpt7/compat_test.dart`・`cross_test.dart`）。

| 指摘 | 確かめたこと | 原因と直し方 |
|---|---|---|
| G1 履歴が 300 件を超えると、もう払った 4,000 円をもう一度聞く | そのとおり | 実際に引いた額の正本は履歴の行だけなのに、超えると消していた。**済んだ支払いの引いた額と、残高に戻した額の行は、古くても消さない**（`history_rows.dart`）。公開中の版が消した分は、控えから戻す |
| G2 違う額を打って引いたあとで確定が変わると、残りが間違う | そのとおり | `rowPayments` の 1 つの数に「引いた額」と「済んだと確かめた額」が混ざっていた。**引いた額（事実）と、確かめた範囲（そのときの請求の様子つき＝`settled`）に分けた** |
| G2b 額を打ったときだけ、見せた額のままかを確かめていない | そのとおり | 打った額は、見せた額についての答え。**取引の中で、額もいつも比べる**（`_seenDraw`） |
| G3 別の確定が訂正されて、消した確定と同じ額になると消える | そのとおり | 前から並んでいるメールまで、内容（カード・日・額）で「消したもの」と照合していた。**前からある明細は、メールの ID で見る**（`reconcile.dart` の `isOwn`） |
| G4 分からない差額を、保存の側で一括処理から外していない | そのとおり（いまの画面からは起きない） | `applyDraws` が、画面が外している前提だった。**取引の中でも外す** |

**共通の原因**: 「実際にいくら引いたか」という事実が、消えることのある場所と、別の意味と混ざった場所にしか無かったこと（G1・G2）と、判定を画面や内容の照合に任せていたこと
（G2b・G3・G4）。5 件それぞれに例外を足さず、記録の意味を 2 つに分け、正本を消さず、判定を取引の中・メールの ID に寄せた。設計は `docs/bill-difference-proposal.md` §2。

**期待値を変えたテストは 1 件**（`test/stale_screen_test.dart`「引き落とし: 見込みが変わったら…」）。G2b の指摘そのもの。

| | 変える前 | 変えたあと |
|---|---|---|
| 見込み 12,000 円の画面を開いている間に 15,000 円に変わり、11,800 円と打って引く | 引く（残高 88,200） | 断る（残高 100,000 のまま）。開き直して 11,800 円と打てば引く（88,200） |

給料・入金の通知は、打った額なら見込みが変わっていても受け取る、のまま（入金は、打った額の全部が事実で、残りを聞く仕組みが無い）。

**自分で足したテスト・広げた乱数で見つけて直したもの**（GPT の指摘には無いもの。はじめの 2 件のほかは、`2552369` からあった）
- 違う額で引いて「多く引いた」分を残高に戻したあと、どの処理から戻したことになるかで、確かめた範囲が残ったり外れたりした（作っている途中）→ 戻した行も「請求の様子」に入れた
- 三井住友・A・Amazonマスターをまとめると、違う額を打った 1,000 円を、まとめただけで聞いた（作っている途中）→ `keepSettled`
- いまの版で届いた確定のメールがなくなっている間に、公開中の版で保存し直すと、戻ってきた確定が「前の版で届いていた」ことになり、差額を聞かずに消えた → `KeptRecords.seen`
- **届いていた確定がなくなっている間に、同じ月の別の請求 980 円を引くと、戻ってきた確定 1,000 円に充てていた**。取り消すと、980 円がどこからも引かれなかった →
  戻ってきただけの確定は、充て先を決め直さない（`_isBack`）。本人が消した確定で引いた額も、同じように、戻ってきた別の確定に充てていた
- 確かめた請求の中身を別のカードに直している間に確定がなくなって戻ると、確かめた額をもう一度聞いた。見込みで引いた請求の確定を消している間に、カードをデビットに変えて、
  確定を戻しても、同じだった（多く引いた額の記録も消えた）→ 戻ってきた確定に書いてある額を使う（`_writtenBack`）
- 導入の前に届いていた確定が 2 通ある月で、片方がなくなって戻ると、引いた 1,500 円を 2 通の両方に数えて、残り（1,500 円か 7,500 円）が消えた → そろって戻ったときは、そろって
  いない間の姿を書き留めない（`keepCounted`）。もう書いてある分を、額の同じ別の 1 通へ移さない（`_splitPayments`）
- **確認待ちに「0 円」と打って引くと、「残高に入っている」と確かめたのと同じ記録になっていた**。見込み 10,000 円が実際は 0 円だったあとで確定 14,000 円が届くと、4,000 円しか聞かず、
  10,000 円がどこからも引かれなかった。G2 と同じ原因（引いた額と、確かめた範囲の混同）→ カードの請求・銀行の確定では、0 円も、引いた額として履歴に残す（取り消しもできるようになった）
- **見込みの分が 1 円も入っていない確定に、ほかの処理（消した確定で引いた分）だけを充ててあるとき、それを取り消すと、確定が見込みで全額済みになった**。
  見込み 5,000 円で引き、確定が 5,000 円と 3,000 円、3,000 円も引いたあとで、その 3,000 円の確定が別の 4,000 円に替わり、引いたのを取り消すと、4,000 円が
  どこからも聞かれない → 見込みで引いた請求の確定には、いつも見込みの分を書く（入っていなければ 0 円。`difference_notes.dart` の `_record`）
- 定期 980 円を A から B に直したあと、A の確定 980 円のメールがなくなっている間に B の請求を引き、メールが戻ってから取り消すと、**B のほかの買い物 1,000 円まで、A の確定で
  払ったことになって消えた** → 何の分を引いたかは覚え書きに書いてあるので、額で推定する前に見る（`_chargedElsewhere`）

**独立した見直し（別のエージェント）で見つかった 6 件**（全部そのとおりで、直した。手計算は `test/review_7_test.dart`）

| # | 何が起きたか | `2552369` では | 直し方 |
|---|---|---|---|
| 1 | 引いた確定の中身を、もう 1 通がなくなっている間に、締め日・支払い方を変えると、もう一度引いた | 正しい（作っている途中の後退） | 「そろって戻ったら書き留めない」を、見込みで引いた分のある請求だけにする（`keepCounted`） |
| 2 | 同じ内容のメールが 2 通あるカードの名前を変えると、明細が増えた | 正しい（後退） | 名前を変えるとき、覚え書き（`rowTraces`）の中の名前も変える（`renameInRowTraces`。以前の版のデータの方と同じ関数） |
| 3 | 一部だけ引いた確定を消している間にカードを変えると、戻したときに残りが消えた | 同じ | 一部だけの記録は、消さない（`_splitPayments`） |
| 4 | 多く引いた分を残高に戻したあとで、消した確定を戻すと、戻した分を聞かなかった | 同じ | 払ったのは「引いた額 − 戻した額」（`_countReturned`） |
| 5 | 引いた定期を別のカードに直したあとで、もとのカードの確定の額が直ると、同じ 980 円を 2 回充てた | 同じ | もう充てて書いてある分を引いてから探す（`_movedIn`） |
| 6 | 公開中の版が古い行を消したあと、件数が 300 を下回っていると、消された行を戻さなかった | 作っている途中 | 件数・日付ではなく、控えに並んでいた順で、後ろが切れているかを見る（`trimmedRows`） |

**支払った合計と確定の合計を、乱数の操作順で比べて見つけたもの**（同じ乱数を `2552369` にも流して、後退が無いことを見ながら直した。どれも前からあった。手計算は
`test/review_7_test.dart` の「引いた額・確定の額は、1 回だけ数える」、乱数は `test/conservation_invariant_test.dart`）。
共通の原因は 2 つ: **① 引いた額（事実）ではなく、見込みの額・確定の額で数えている所が残っていた ② 確定がそろっていない間だけの姿で決めていた**
- ① 多く引いた分を残高に戻しても、もう 1 通の確定が、戻した額の分だけ済んだことになっていた（三井住友 6,000 円を引いて、確定が 5,000 円と 5,000 円、1,000 円を戻すと、
  残りの 5,000 円を 4,000 円しか聞かない）→ 充てるのは「引いた額 − 戻した額」（`CardBills._returnedOf`）
- ① ほかのカードの確定に充ててある額を、もとの請求の確定にも充てていた → `_usedByOthers`。その確定がなくなっている間も → `_usedByLost`
- ① 0 円と打って済ませた請求の中身を、確定から引いていた → 引いた額まで（`_markAgain`）。0 円の処理を取り消すとき、履歴の行を先に消していたので、「見込みの額を引いた」と
  書き留めていた → 印と一緒に消す（`reopenDraw`）
- ① 見込みで引いた月の確定 2 通のうち 1 通のメールがなくなると、残った 1 通は、足りなくても全額済みになっていた → 何も書いていない確定も決め直す（`matchEstimates`）
- ② 2 枚で 1 通の確定が 2 通ある月に、三井住友の支払い方を変えて戻すと、見込みで引いた分の入っていない 1 通が消えた → 全部の 1 通に書く（`_pinCounted`）
- ② 確定がない間に見込みで引いた請求を、戻った確定の額が直っただけで、もう一度聞いた → 覚え書きを、ここでも使う（`_releaseGone`）。一部を引いた確定がない間に、残りを
  見込みで引いた分も → `_drawnSince`
- ② 確定そのものを引いた処理を、その確定がなくなっている間に、ほかの 1 通へ充ててあると、戻ったときに 2 回数えた → その 1 通の分だけ（`_payAgain`）。全部を引いた確定に、
  ほかで多く引いた分を充てて、多いことが見えなくなるのも同じ（`_Matching.fixed`）

メールの消失が関わるものは、乱数のテスト（`mail_loss_invariant_test`）に、「差額を全部の確定で聞く」「違う額を打って引く」を足して見つけた。前の回は、差額の機能を有効にした形では、
決まった種しか流していなかった。いまは、ふだんのテストで両方の形を流す。

**直さなかったもの**（乱数の種 600367・600400。前の版でも同じ）: 同じ請求の確定が 2 通あって、見込みで引いた額を充ててあった方のメールだけがなくなると、引いた額を残りの
1 通に充て直すので、確認待ちの残りが減る。訂正の通知が別のメールで届いて、古い方を捨てたのなら正しい。別々の引き落としだったのなら、聞く額が足りなくなる。どちらかはメールからは
分からない。充て直さないようにすると、GPT の独自テスト（確定がなくなった・替わったあとは、いまある確定から計算する）と、前に決めた動きの両方に反するので、変えなかった
（限界として `docs/bill-difference-proposal.md` §7）。

**公開の前に直すべきもので、残っているものは無い**（分かっている範囲で）。残っている限界は `docs/bill-difference-proposal.md` §7。
