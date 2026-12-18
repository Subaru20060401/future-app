# テスト方針（Phase 1 案）— 2026-12-18

## 1. 今の状態（2026-12-18、`58d564a`）
- 787 成功・2 スキップ・1 失敗（`test/payday_calendar_test.dart:142`。日付に依存。調査 B-1）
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
5. **時計は必ず固定する。** `AppState()`（今）や Store・ViewModel を作るときは固定の時計を渡す（Phase 2 で全テストを直し、
   時計を渡さない作り方をテストで検出する）
6. 外部（Gmail・Drive・Calendar・Gemini・保存先）は偽物（fake）に差し替える。モックの呼び出し順ではなく入出力で確かめる
7. 実データは使わない。架空データ（`test/support/rich_fixture.dart` など）だけ

## 3. 種類と置き場所
| 種類 | 対象 | 置き場所（Phase 4 以降） |
|---|---|---|
| Domain の単体 | 予想・締め日・請求の月・給料・定期（開始/終了月）・分割/ローン・確認待ち・自由に使える金額・変化理由・シミュレーション | `test/domain/` |
| 差分テスト | 旧 AppState と新 `ForecastEngine` を同じデータで比べる（架空データ＋乱数で作る大量のデータ） | `test/domain/forecast_parity_test.dart`（Phase 4〜5 の間だけ。旧を消すときに外す） |
| Store・Repository | 取引・保存の直列化・一時保存・復旧点・false・取り込みの鍵・自己修復・往復・古いバックアップ・Undo | `test/data/` |
| Service | 偽の HTTP で Gmail・Drive（付加情報だけの判定）・Calendar の入出力 | `test/data/services/` |
| ViewModel | 画面の状態（読み込み・空・失敗・データ）と操作（Command）。`ProviderContainer` で偽物に差し替え | `test/ui/<feature>/` |
| Widget | 表示・はみ出し（幅 320/390/PC、文字 1.3 倍）・タップ領域・読み上げ・操作の流れ | `test/ui/<feature>/` |
| 自動同期 | きっかけ（起動・復帰・表示・オンライン・変更・日付・定期）、単一実行、バックオフ、非表示で止まる、タイマーの破棄、複数タブ、ループしない | `test/sync/`（偽の時計とタイマー: `fake_async`） |
| 失敗 | 通信失敗・認証切れ（画面を出さない）・クォータ・一部失敗（反映しない） | `test/sync/`・`test/data/` |
| 保存の途中終了・復旧 | 今の `storage_recovery`・`save_paths` を Store に向け直す | `test/data/` |
| 日付 | 0 時・月末・年末年始・うるう年をまたぐ | `test/domain/`・`test/sync/` |
| 移行 | 古いバックアップ（2026-11 以前の形・メールから予定のデータ入り）を読む | `test/data/migration_test.dart` |
| 依存の向き | `docs/architecture-plan.md` §1 の規則 | `test/architecture_test.dart` |
| 撮影（手動） | 全画面の前後比較 | `test/screenshots/capture_test.dart`（`--dart-define=CAPTURE=...` のときだけ動く） |

## 4. CI（Phase 2 で追加）
- 新しい workflow `.github/workflows/pr-check.yml`: `pull_request`（作成・更新）で
  `flutter pub get` → `flutter test` → `flutter analyze --no-fatal-infos lib/` → `flutter build web --release --base-href /future-app/`
- **デプロイしない**（Pages の権限を持たない。`deploy-web.yml` は触らない）
- ⚠️ `flutter analyze` は info があると終了コード 1 になる（今 52 件の非推奨予告）。`--no-fatal-infos` で warning 以上を失敗にする
- 失敗時はテストのログを成果物として残す

## 5. 各段階で流すもの
各 Phase の終わりに: 全テスト・解析・Web ビルド・撮影（画面に触れた段階）。結果は `docs/migration-progress.md` に記録。
