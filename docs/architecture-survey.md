# 現状調査（Phase 0）— 2026-12-18

対象: `main`（`58d564a`、公開中の版と同じ SHA であることを公開サイトの `main.dart.js` で確認）。
作業ブランチ: `claude/zen-heisenberg-xq1194`（main から作り直し。未コミットの変更なし）。
**過去の設計文書ではなく、現在のコードを根拠にする。** 行番号はこの時点のもの。

## 1. 変更前の記録（ベースライン）

| 項目 | 値 |
|---|---|
| Flutter / Dart | 3.50.0 stable / 3.14.0 |
| `flutter test` | 786 成功・2 スキップ・**1 失敗**（下記 B-1。日付に依存するテストが 12/18 に落ち始めた）（2026-12-18 訂正: 記録した実行ログ `+786 ~2 -1` のとおり成功は 786） |
| `flutter analyze lib/` | 52 件（すべて `material_ui` 移行の予告 info） |
| `flutter analyze`（test 込み） | 86 件（上記＋test の warning 2・info 9） |
| `flutter build web --release` | 成功・48 秒。`main.dart.js` 6.33MB（gzip 1.61MB）、`build/web` 55MB |
| lib | 82 ファイル・27,397 行。うち `app_state.dart` 6,367 行、`gmail_service.dart` 1,917 行 |
| test | 77 ファイル・12,988 行。`test()` 638・`testWidgets()` 60 |

性能（VM 上の計測。`docs/screenshots/before/` と同じ架空データ。大量＝明細 2,023 件・シフト 400 件）:

| 計測 | 通常 | 大量 |
|---|---|---|
| `forecastMonths(count: 3)` 1 回 | 12.8ms | 12.7ms |
| ホームの数字（今月末・来月末・翌々月末・最低残高・不足日） | 34.3ms | 50.4ms |
| `homeNotices` | 4.9ms | 5.9ms |
| `exportJson` | 5.2ms（23,707 字） | 22.4ms（702,654 字） |
| `saveData` 1 回 | 12.0ms | 29.4ms |
| 端末に保存した量（SharedPreferences の合計） | 16,742 字 | **472,956 字**（一時保存で 1 回の編集ごとに約 2 倍を書く） |
| ホームを 1 回描くときの `forecastMonths` 呼び出し | **6 回** | — |
| `notifyListeners` 1 回でホームが描き直すときの呼び出し | **6 回** | — |

ブラウザ（Chromium・ローカル配信・通常データ）: 読み込み → ホームの文字が出るまで 1.4〜2.1 秒、JS ヒープ 48MB。
⚠️ ネットワークの遅延・実機の CPU は含まない。

スクリーンショット: `docs/screenshots/before/`
- `*__w390.png` … 全 15 画面（テスト環境で、同梱の日本語フォントとアイコンを読み込んで描画。撮り方は `test/screenshots/capture_test.dart`）
- 主な 5 画面（ホーム・カレンダー・やること・支払い・設定）は 320 / 390 / タブレット 820 / PC 1280・文字 1.3 倍・空・大量。ホームはマイナス残高・大きな金額も
- `browser_*` … 実際のブラウザ（Chromium、時計を 2026-11-20 10:00 に固定）で 5 タブ × 幅 390 / 1280
- ⚠️ カレンダー・支払いの画面は時計ではなく実際の日付（`DateTime.now()`）を読むので、撮った日によって表示月が変わる（下記 C-6）

## 2. 現在の構成

```
main.dart … 起動・テーマ・タブ・起動時の同期・自動保存（ドライブ）・不足の見込みの監視
AppState（ChangeNotifier、6,367 行、公開メンバー 291、notifyListeners 98 か所）
  ├ 全家計データ（シフト・勤務先・明細・分割・定期・ローン・予定・残高・履歴・確認待ちの記録 …）
  ├ 集計・予想（forecastMonths ほか）、確認待ち、ホームの通知
  ├ 保存（一時保存・復旧点・直列化）、取り込み（鍵）、自己修復、バックアップ
  ├ カレンダーへの書き出し、メールから予定の提案、CSV 取り込み、表示の設定
lib/finance, lib/models … 純粋な部品（2026-11 に分けた。AppState からだけ使う）
GmailService.instance（1,917 行）… 認証・トークン・Gmail 取得・解析・キャッシュ・Drive/Calendar API の生成・診断
DriveSync.instance / GeminiClient.instance / LockService.instance / NotificationService.instance … シングルトン
gmail_sync.dart … 同期の関数とモジュール変数（実行中の Future・最後の結果の ValueNotifier）
画面 21・部品 23 … 17 画面が context.watch<AppState>() で AppState 全体を監視
```

良い点（残す）: 予想を 1 つの行の並びから作る（`forecastMonths`）、純粋な日付規則・予想の部品、保存の一時保存と復旧点、
取り込み中の鍵、確認待ちの二重処理防止、ドライブ同期で勝手に上書きしない判定（`decideSyncState`）、手計算テストと回帰の記録。

## 3. 設計上の問題（根拠つき）

### A. 責任の集中
- A-1 **AppState が全部を持つ**: `lib/app_state.dart:302` の 1 クラスにデータ・計算・保存・同期の後始末・画面用の文言
  （`homeNotices` の文言 `:2573`）まで入っている。公開メンバー 291 のうち、画面から使われないものも 12（テストだけ 10・どこからも 2:
  `hasPayment`・`setSubscriptionMethod`）
- A-2 **画面が AppState 全体を監視**: 17 画面が `context.watch<AppState>()`。どのデータが変わっても画面全体を描き直し、
  そのたびに予想を 6 回計算する（上の計測）。予想の結果を共有・記憶する仕組みが無い
- A-3 **シングルトンとモジュール変数**: `GmailService.instance` 44 か所、`DriveSync.instance` 11、`lastGmailSync`
  （`gmail_sync.dart:88`）・`lastDriveSyncState`（`drive_sync.dart:230`）・`_inFlight`（`gmail_sync.dart:115`）がグローバル。
  テストで差し替えにくく、状態がどこで変わるか追いにくい
- A-4 **GmailService が 5 つの役割**: 認証・トークン保存、Gmail の取得、明細の解析、解析のキャッシュ、Drive/Calendar API の生成
- A-5 **起動・同期の段取りが画面にある**: `main.dart:181-209`（`_MainNavigationScreenState.initState`）で起動時の同期を順に呼び、
  `:218`・`:231` で AppState にリスナーを足して外さない
- A-6 **画面の中の業務判断**: 支払い画面の絞り込み・並べ替え、ダイアログでの複数の AppState 呼び出しの順番（例: 入金前の確認）などが画面にある。
  ViewModel が無いので、画面の操作の手順をテストしにくい

### B. 不具合（今回見つけたもの）
- B-1 **テストが実際の日付で落ちる**: `test/payday_calendar_test.dart:142`。テストは今日を 2026-10-15 に固定しているが、
  `removeWorkplace` が `clockNow()`（実際の日付）を読むため、12/18 には 11/25 の給料日を「もう来た」とみなして予定を消さない。
  テストの作りの問題（アプリの動作は正しい）。**時計を固定しない AppState を使うテストが 36 ファイル**あり、同じ形で落ちうる
- B-2 **チップの文字が出ない**: 支払い画面の「カード：すべて」「並び」「引落確定も表示」が □ または空白になる
  （`docs/screenshots/before/payment__w320.png`・`browser_payment__w390.png`）。`main.dart:132` の `chipTheme.labelStyle` に
  フォントの指定が無く、同梱の NotoSansJP ではなく Roboto＋ネットの代替フォントで描くため。オフライン・読み込み前は出ない
- B-3 **自動保存が「画面の通知」でも動く**: `main.dart:231` のドライブ自動保存は `notifyListeners` のたびに 15 秒の予約をし直す。
  データが変わっていない通知（取り込み中の表示など）でも確認の通信が走る
- B-4 **ドライブの確認で毎回ファイル全体を落とす**: `drive_sync.dart:166` の `read()` は判定のためだけに全データ
  （利用者の実データで約 670KB）を取得する。2 分ごとに確認すると 1 時間で約 20MB
- B-5 **複数タブで古い内容で上書きしうる**: Web で 2 つのタブを開くと、それぞれがメモリに全データを持ち、
  後から保存したタブが先のタブの変更を上書きする（`localStorage` の変更を他のタブで検知していない）

### C. 画面・UI
- C-1 ホームが 13 項目と長い（`income_screen.dart:575-605`）。PC では左右 2 列（`docs/screenshots/before/home__pc.png`）
- C-2 財布の行の説明が幅 390 で折り返して金額と詰まる（`home__w390.png`）
- C-3 「更新」ボタンが画面ごとにある（ホーム `income_screen.dart:635`、支払い `payment_screen.dart:89`）。同期状態の表示がホームだけ
- C-4 設定画面が 1 本の長いリスト（約 30 項目）。「メールから予定（試験中）」が普段の設定に並ぶ
- C-5 テーマは `main.dart` に直書き。`lib/ui/tokens.dart` の色・余白と、各画面の `Colors.xxx` 直書きが混在
- C-6 カレンダー・支払いなど 10 ファイル以上で `DateTime.now()` を直接読む（`payment_screen.dart:34` ほか）。
  時計を固定したテスト・撮影で表示がずれる。日付が変わっても画面の「今日」が更新されない

### D. 同期・自動更新
- D-1 Gmail の取得は起動時と手動だけ。開いたまま・復帰時・通信の復旧時には動かない
- D-2 ドライブは起動時の判定と、変更後 15 秒の自動保存だけ。他の端末の変更は開き直すまで来ない
- D-3 失敗時の再試行の間隔（指数バックオフ）・オフラインの検知・日付の変わり目の処理が無い

### E. テスト
- 金額の計算・保存・同期の判定は厚い（手計算・回帰・保存の途中停止・競合）
- 無いもの: 画面の操作手順のテスト（ViewModel が無い）、自動同期のタイミング、複数タブ、日付の変わり目、大量データの性能、PR での CI
- B-1 のとおり時計の固定が徹底されていない

### F. 不要になる機能（Phase 3 で削除）
「メールから予定を探す」: lib 5 ファイル 1,959 行（`mail_schedule_*`・画面・確認シート）、`gmail_service.dart:905-1000` の取得、
AppState の提案・対応関係（82 か所）、設定の項目、ホームの確認待ち、テスト 9 ファイル 1,987 行。
保存キー `saved_schedule_suggestions`・`saved_mail_entity_links`・`local_mail_schedule_rules`・`local_mail_schedule_scan_at`。
登録済みの予定・シフトは提案と独立している（`ShiftData`・`EventData` に提案への参照は無い）ので、提案を消しても予定は残る。

### G. 保存・データ
- 保存キー 70 以上、家計データは `_persistedValues` で一括。キーと JSON の形は 2026-11 から変えていない
- 1 回の編集で全キーを一時保存と本体の 2 回書く（大量データで約 95 万字）。localStorage の上限（多くのブラウザで約 5MB）に近づく恐れ
- Gmail の解析キャッシュ（`saved_gmail_msg_cache_v1`）も同じ localStorage にある

## 4. Flutter 公式ガイドとの差

`docs.flutter.dev/app-architecture`（guide・recommendations・case study、2026-12-18 に確認）の要点と現状:

| 公式の推奨 | 強さ | 現状 |
|---|---|---|
| UI 層とデータ層を分ける | 強く推奨 | AppState が両方を持つ |
| Repository パターン（Repository と Service） | 強く推奨 | 無い（AppState と GmailService） |
| View と ViewModel（MVVM）。View にロジックを置かない | 強く推奨 | ViewModel が無い。画面に判断がある |
| 一方向のデータの流れ | 強く推奨 | 画面が AppState のフィールドを直接書き換える箇所がある |
| 不変のデータモデル | 強く推奨 | モデルは可変（`p.cardName = …` など） |
| 依存性の注入（グローバルな物を作らない） | 強く推奨 | シングルトン・モジュール変数 |
| Command で操作を扱う（実行中・エラーの状態） | 推奨 | 画面ごとに bool で管理 |
| Domain 層（use-case）は必要なときだけ | 条件付き | 予想の計算は複雑で複数の画面が使う → 必要 |
| ChangeNotifier を使う | 条件付き（好みで選ぶ） | 使っている |
| 各 Service・Repository・ViewModel の単体テスト、偽物（fake）で試す | 強く推奨 | 一部だけ |
