# テスト方針 — 2026-12-18（設計レビュー第 1 回を反映）、2026-12-24 に実装後の置き場所へ更新

## 1. 状態
**今（2026-12-28）**: 3,846 件。UTC と `TZ=Asia/Tokyo` の両方で全件を流す。下の「弱いところ」は全部埋めた
（時計の固定は `architecture_test` で検査、自動同期は `sync_coordinator_test`、複数タブは `tabs_test`、日付の変わり目は
`forecast_month_turn_test`、性能は `test/perf/`（計測のときだけ）と `docs/perf/`、PR の CI は `pr-check.yml`）。

**始めたとき（2026-12-18、`58d564a`）**
- 786 成功・2 スキップ・1 失敗（`test/payday_calendar_test.dart:142`。日付に依存。調査 B-1）（2026-12-18 訂正: 記録した実行ログ `+786 ~2 -1` のとおり成功は 786）
- 強いところ: 手計算テスト（`forecast_hand_calc`・`wallet_forecast`・`subscription_start_month`・`due_items` など）、
  回帰の記録（`test/regression/`）、保存の途中停止・false・競合（`storage_recovery`・`save_paths`・`import_lock`・`reviewer_concurrency`）、
  依存の向き（`architecture_test`）
- 弱いところ: 時計を固定しない AppState を使うテストが 36 ファイル、画面の操作手順（ViewModel が無い）、自動同期のタイミング、
  複数タブ、日付の変わり目、大量データの性能、PR での自動の検証が無い

## 2. 決まり
1. **金額の正しさは手計算で確かめる。** 期待値はコメントに書いた計算から。今の出力をそのまま正解にしない
2. 回帰の記録（`test/regression/`）は「その時点の出力」。意図して変えたときだけ記録し直し、変わった項目と理由をコミットに書く
3. **テストを通すためだけに期待値を変えない。** 仕様変更で変えるときは、前後の値と理由をコミットと `docs/migration-progress.md` に書く
4. 不具合を隠すためにテストを消さない・スキップしない
5. **時計は必ず固定する。** テスト用の入口 `HouseholdHarness`（以前の AppState。5-8）や Store・ViewModel を作るときは固定の時計を渡す（Phase 2 で全テストを直し、
   時計を渡さない作り方をテストで検出する）
6. 外部（Gmail・Drive・Calendar・Gemini・保存先）は偽物（fake）に差し替える。モックの呼び出し順ではなく入出力で確かめる
7. 実データは使わない。架空データ（`test/support/rich_fixture.dart` など）だけ

## 3. 種類と置き場所
| 種類 | 対象 | 置き場所（Phase 4 以降） |
|---|---|---|
| Domain の単体 | 予想・締め日・請求の月・給料・定期（開始/終了月）・分割/ローン・確認待ち・自由に使える金額・変化理由・シミュレーション | `test/domain/` |
| 差分テスト | 移す前の AppState の出力（記録）と、移した後の出力を同じデータで比べる（架空データ＋乱数で作る 120 件） | `test/regression/parity_test.dart`・`parity_hashes.json`（4-1 で作った。記録の取り直しは理由をコミットに書く） |
| Store・Repository | 取引・保存の直列化・一時保存・復旧点・false・取り込みの鍵・自己修復・往復・古いバックアップ・Undo | `test/data/` |
| Service | 偽の HTTP で Gmail・Drive（付加情報だけの判定）・Calendar の入出力 | `test/drive_sync_test.dart`・`gmail_*_test.dart`・`google_calendar_sync_test.dart`・`test/data/timeout_client_test.dart` |
| ViewModel | 画面の状態（読み込み・空・失敗・データ）と操作（Command）。`ProviderContainer` で偽物に差し替え | `test/ui/features/` |
| Widget | 表示・はみ出し（幅 320/390/PC、文字 1.3 倍）・タップ領域・読み上げ・操作の流れ | `test/ui/features/`・`test/ui/contrast_test.dart`（全画面の読みやすさ） |
| 自動同期 | きっかけ（起動・復帰・表示・オンライン・変更・日付・定期）、単一実行、バックオフ、非表示で止まる、タイマーの破棄、複数タブ、ループしない | `test/app/sync_coordinator_test.dart`（偽の時計とタイマー: `fake_async`） |
| 失敗 | 通信失敗・認証切れ（画面を出さない）・クォータ・一部失敗（反映しない） | `test/app/`・`test/gmail_sync_safety_test.dart`・`test/data/` |
| 保存の途中終了・復旧 | 入口（`HouseholdHarness`）を通した試験（`storage_recovery`・`save_paths`・`import_lock`）はそのまま残し、Store の部品を直接試す試験を足す（4-4: `test/data/household_store_test.dart`・`import_gate_test.dart`・`startup_writes_test.dart`） | `test/data/` |
| 日付 | 0 時・月末・年末年始・うるう年をまたぐ | `test/forecast_month_turn_test.dart`・`test/bank_holiday_test.dart`・`test/domain/` |
| 性質（乱数） | どんな家計でも成り立つはずのこと。処理しても月末が変わらない・共有した計算と作り直した計算が同じ・変化理由の合計が月末の差と一致する | `test/forecast_handling_invariant_test.dart`・`forecast_shared_calc_test.dart`・`forecast_change_test.dart` |
| 移行 | 古いバックアップ（以前の版が書いたもの）を読む・取り込めないものを断る | `test/backup_import_test.dart`・`test/fixtures/backups/` |
| 起動・入金の守り | 読めないときの保護、連打・再起動・保存失敗のあとの再操作 | `test/startup_phase_test.dart`・`test/double_receipt_test.dart`・`test/save_retry_stamp_test.dart` |
| 依存の向き | `docs/architecture-plan.md` §1 の規則 | `test/architecture_test.dart` |
| 撮影（手動） | 全画面の前後比較 | `test/screenshots/capture_test.dart`（`--dart-define=CAPTURE=...` のときだけ動く） |

## 4. CI（Phase 2 で追加済み）
- 新しい workflow `.github/workflows/pr-check.yml`: `pull_request`（作成・更新）で
  `flutter pub get` → `flutter test` → `flutter analyze --no-fatal-infos lib/` → `flutter build web --release --base-href /future-app/`
- **デプロイしない**（Pages の権限を持たない。`deploy-web.yml` は触らない）
- ⚠️ `flutter analyze` は info があると終了コード 1 になる（今 52 件の非推奨予告）。`--no-fatal-infos` で warning 以上を失敗にする
- 失敗時はテストの結果（JSON）を成果物として残す（7 日）
- ⚠️ CI は手元の 4 倍ほど遅く、1 つのテストが 30 秒を超えると打ち切られて失敗になる。乱数の家計を回すテストは、**1 つが手元で 5 秒以内**に
  なるように分ける。手元で `--timeout` を延ばして確かめない（延ばしていて、CI の失敗に気づかなかった。2026-12-24）

### 4.1 日付・時刻に依存しないことの確かめ方（Phase 2）
- 静的な検査（`test/architecture_test.dart`）: テストで `HouseholdHarness`・`HouseholdSession` を時計なしで作らない／入口（`HouseholdHarness`）は転送だけで、計算・判定を持たない／テストのデータを `DateTime.now()` で作らない
  （例外はトークンの期限を見る 3 ファイルだけ）／`lib` で `DateTime.now()` を読む箇所を表で固定（増えたら落ちる）
- 画面の「今日」は注入した時計（`todayProvider`・`nowProvider`）。`test/screen_clock_test.dart` で、時計を 2031 年にしても画面がその月を出すことを確かめる
  （`DateTime.now()` に戻すと落ちることも確かめた）
- タイムゾーン: UTC（CI）と `TZ=Asia/Tokyo` の両方で全テストが通ることを確かめた（2026-12-18）
- ⚠️ 試してだめだったこと: `faketime`（libfaketime 0.9.10）で日付をずらして全テストを流そうとしたが、`flutter_tester` が止まる・
  Dart VM が異常終了する（`os_linux.cc: unreachable code`）ため使えなかった。日付をずらした実行は、時計の注入（上）で代える

### 4.2 Windows（2026-12-23）
- `architecture_test` は Windows でも同じに動く: パスを `/` にそろえてから比べ、**検査するファイルが 0 件なら失敗** にする
  （区切りの違いで何も見つからずに成功するのを防ぐ）。PR の CI の `windows-architecture` で、ソースを読むテスト 3 つを Windows で流す

### 4.3 守りのテストの確かめ方（2026-12-23）
- 守り（検証・二重の防止・起動の保護など）を足したら、その守りを外してテストが落ちるかを見る。落ちなければテストが足りない
- 以前の版との互換は、以前の版が実際に書いた架空データ（`test/fixtures/backups/`）で確かめる。手で作った JSON だけにしない

## 5. 各段階で流すもの
各 Phase の終わりに: 全テスト・解析・Web ビルド・撮影（画面に触れた段階）。結果は `docs/migration-progress.md` に記録。

## 6. 設計レビュー（第 1 回）を受けて足すテスト
採否と理由は `docs/architecture-plan.md` §15（実装で変えた所は §16）。ここは確かめ方だけ。どれも足し終えた（見出しは今の置き場所）。

### 6.1 複数タブ（S2）— `test/tabs_test.dart`
2 つの Store が同じ保存先（偽の localStorage）と偽の `storage` イベントを共有する形で再現する。
- 編集の権利は 1 つのタブだけが持つ。権利の無いタブの保存は断られ、データが変わらない
- 「このタブで続ける」で、もう一方が取れる。取るときに最新を読み直す（権利の期限は作らなかった。印だけで決まる）
- 保存の直前に永続化済みのリビジョンが読んだものと違えば保存しない（古い状態からの上書きを断る）
- 保存の途中（全キーの一部だけ書いた時点）で届いたイベントでは読み直さない。`saved_store_revision` のイベントだけで読み直す
- 一時保存が残った状態での読み直しは、起動時と同じ回復を通る
- Web Locks が無い場合（偽で無効にする）も、リビジョンの確認で上書きを断る
- 同期（Gmail・ドライブ・カレンダー）は権利を持つタブだけが動く

### 6.2 ドライブの同時更新（S3）— `test/drive_lineage_test.dart`・`test/drive_push_pull_test.dart`
偽のドライブ（版の ID・`appProperties.baseRev`・版の一覧・消える版・2 つのファイル）を作る。
- メタデータの `headRevisionId` が前回と同じなら中身を落とさない（落とした回数を数える）
- 書く直前に版が進んでいたら書かない
- 書いた後に、自分の版の直前が元にした版でなければ競合になり、間の版が `keepForever` になる
- 書いた後の検証に失敗したら「検証待ち」が残り、次の回にやり直す。その間「最新」と出さない
- 相手の端末: 最新の版の `baseRev` が自分の知っている版と違えば、取り込まず競合になる
- 2 つのファイル: 作成時刻が最も古いものを正本に選び、自動で消さない。中身が違えば競合
- 古い版のアプリの書き込み（`baseRev` 無し）: 未同期の変更があれば競合、無ければ確認を経て取り込む
- 上書きされた版が消えていた（偽で消す）ときに、黙って成功にしない
- 判定に時刻と端末名を使わない（同じ時刻・同じ端末名でも版の ID で区別できる）

### 6.3 旧バージョンとの混在（A7）— `test/older_records_test.dart`・`test/domain/kept_records_test.dart`・`test/domain/newer_fields_test.dart`・`test/gpt4/`・`test/backup_import_test.dart`・`test/salary_migration_test.dart`
- 古い版が保存した状態を読むと、控え（`kept_records.dart`）から、失われた終了月・処理の記録・明細などを戻す
- 古い版でカードの名前を変えた・まとめたデータで、引いた請求をもう一度引かず、まだの請求を消さない。決まらなければ聞く
- 古い版のデータをドライブから取り込むときは確認を経る。確認までドライブへの自動保存は止まる
- 古い形式のバックアップ（2026-11 以前・メールから予定のデータ入り）を読める。メールから予定のデータは読み書き・書き出しの対象外で、
  保存先からは消さない（Q5）

### 6.4 編集中の入力（A8）— `test/app/sync_coordinator_test.dart`・`test/edit_check_test.dart`
- 編集中（フォームを開いている）はドライブの自動の取り込みが待つ。保存は続く
- 編集の元にした版と保存時の対象が違えば、上書きせず選ばせる

### 6.5 Riverpod のライフサイクル（A6）— `test/app/providers_test.dart`・`test/app/sync_coordinator_test.dart`・`test/forecast_shared_calc_test.dart`
`ProviderContainer`・偽の時計とタイマー（`fake_async`）で確かめる。
- Provider を作り直す・破棄すると、タイマー・リスナー・購読が残らない（数を数える）
- 非同期の完了が遅れて届いたとき、古い結果を捨てる（世代・取り消し）
- 同期の多重起動をしない（同時に 2 回呼んでも 1 回）
- 復帰（resume）を短い間に繰り返しても、同期は 1 回にまとまる
- Riverpod の自動再試行は無効（`ProviderScope(retry:)`）。失敗時の再試行は自前のバックオフだけで、回数と間隔が決めたとおり
- 家計データが変わらない限り、予想は計算し直さない（計算の回数を数える。調査で 1 回の通知につき 6 回だったもの）

### 6.6 同じ日の順番（A5）— `test/free_to_spend_test.dart`（手計算）
- 同じ日に引き落としと給料があるとき、出金を先に引いて最低残高を求める。例: 今日の残高 ¥10,000、25 日に引き落とし ¥30,000 と給料 ¥50,000
  → 今の計算は 25 日を 10,000 − 30,000 + 50,000 = ¥30,000 とまとめるので、最低は今日の ¥10,000（不足なし）。
  新しい計算は 25 日の出金のあと 10,000 − 30,000 = **−¥20,000** を最低とし、25 日を不足日とする（そのあと給料で ¥30,000）
- 最低残高・不足日・不足の通知・自由に使える金額が同じ規則になっている
- 仕様変更なので、変更前後の値を `docs/migration-progress.md` に記録する

### 6.8 確定との差額（2026-12-28）— `test/bill_difference_test.dart`・`test/bill_difference_invariant_test.dart`・`test/ui/features/bill_difference_screen_test.dart`
- 手計算（設計の表・追加条件・確定がなくなる／替わる／戻る間の処理・公開中の版をはさむ）と、乱数の操作（全部を片付けると、残高は実際に引かれる額だけ減る。
  確定がなくなったままほかの操作をする・消して別の確定が届くも混ぜる。`FROM`・`COUNT` で種を変えられる）
- ほかのテストの確定は導入の日（`differencesSince`）より前なので、差額は出ない。計算を変えたときは、`differencesSince` を過去にした写しでも流す
- `test/paid_amount_test.dart`（手計算）: 実際に引いた額と、済んだと確かめた範囲（2027-01-01）。乱数の方にも、違う額を打つ・訂正で消した確定と同じ額になる・
  履歴を 300 件増やす・公開中の版で保存し直す、を足した
- `mail_loss_invariant_test` は、同じ種を 2 つの形で流す: いままでどおり／差額を全部の確定で聞いて、違う額も打つ（`FROM`・`N`・`SEEDS` で種を変えられる）。
  ⚠️ 新しい機能を足したら、いまある乱数のテストにも、その機能を有効にした形を足す（足さずにいて、戻ってきた確定の不具合を 3 つ見逃していた）
- `test/conservation_invariant_test.dart`（2027-01-01）: どの順番で操作しても、最後に全部を片付ければ、**残高から引いた合計 ＝ 確定の合計**。充て方の正しさではなく、お金の
  合計だけを見るので、作りを知らなくても書け、作りを変えても使える。手計算・いままでの乱数が見逃していた 10 件以上を、これで見つけた（`test/review_7_test.dart`）。
  請求・履歴・`rowPayments` を触ったら、種と形を変えても流す（`FROM=1000 COUNT=500 MODE=pair,pairsubs`）。見つかったら、同じ種を変える前のコードにも流して、後退かどうかを分ける
- GPT の独自テストは `test/gpt4`〜`gpt7` に、入力・期待値を元のまま置く。対象から外したものは、消さずに理由を書いてスキップする

### 6.7 診断ログ（追加改善）— `test/app/event_log_test.dart`
- 300 件・30 日を超えた分が消える
- 記録に金額・カード名・メールアドレス・名前・メールの本文が入らない（入れようとした値が残らないことを確かめる）
