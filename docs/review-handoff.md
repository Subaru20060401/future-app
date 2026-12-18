# レビュー用の案内（GPT による独立レビュー）

## 第 1 回: アーキテクチャ設計のレビュー（2026-12-18、Phase 0〜1 完了時点）— **済み**

指摘（S1〜S3・A1〜A8）はコードと公式資料で確かめ、すべて採用した。採否・検証・理由は `docs/architecture-plan.md` §15、ユーザーの回答は §13、足すテストは `docs/testing-strategy.md` §6。以下は依頼したときの案内（記録として残す）。

### 1. 何をレビューしてほしいか
アプリ全体を MVVM ベースに移す設計（実装はまだ）。特に次を判断してほしい:
1. 層の分け方と依存の向き（`docs/architecture-plan.md` §1・§3）。とくに「家計データは 1 つの Store にまとめ、機能ごとの Repository は
   その取引を使う窓口にする」という、公式ガイドからの意図的な違い（§1 の 💡）
2. 状態管理に Riverpod 3（コード生成なし）を選ぶ判断（§2）。公式の例は provider＋ChangeNotifier
3. 既存の不変条件（金額を静かに間違えないための決まり）を、移したあとも 1 つも落とさない対応表（§5）
4. 自動同期の設計（§6）: きっかけ・間隔・単一実行・バックオフ・複数タブ・古い結果での上書き防止・ループ防止・認証切れ
5. データの互換と移行（§8）: 保存キーと JSON の形を変えない方針、追加するキー、削除する機能のデータ
6. 新機能の仕様（§9）: 変化理由の比較基準と「合計が一致する」作り方、自由に使える金額の定義、終了月、Undo、シミュレーション、ホームの並び
7. 段階とリスク（§11）、とくに「旧 AppState と新しい計算エンジンを同じデータで比べる差分テスト」で後退を防ぐ方法

### 2. 読む順
1. `docs/architecture-survey.md` — 現状の問題（行番号つき）・計測・公式ガイドとの差
2. `docs/architecture-plan.md` — 設計
3. `docs/testing-strategy.md` — テストと CI
4. `docs/design-system.md` — UI の方針
5. 必要に応じてコード: `lib/app_state.dart`（6,367 行）、`lib/main.dart`、`lib/drive_sync.dart`、`lib/gmail_sync.dart`、`lib/finance/`、`lib/models/`
6. 変更前の画面: `docs/screenshots/before/`（テスト環境の描画＋実際のブラウザ `browser_*`）

### 3. 前提（変えないもの）
- サーバー・DB は無い（GitHub Pages の静的配信。データは端末の localStorage と Google ドライブの appDataFolder）
- 保存キーと JSON の形は後方互換（古いバックアップを読める）
- ドライブ同期は勝手に上書き・マージしない（両方変わっていたら選ばせる）
- お金の計算の決まりは `CLAUDE.md`「お金の計算で壊してはいけないこと」

### 4. ユーザーに確認している事項
`docs/architecture-plan.md` §13 の Q1〜Q12（推奨と理由つき）。設計レビューでも妥当性を見てほしい。

### 5. 既知の問題・未確認
- 変更前の時点でテストが 1 件落ちる（日付依存。調査 B-1）。Phase 2 で直す
- Flutter 公式ガイドは 2026-12-18 に docs.flutter.dev で確認（guide・recommendations・case study・command・offline-first）
- 実機（iOS・Android）は確認していない。ブラウザは Chromium だけ
- 撮影はテスト環境の描画が中心（実際のブラウザは主な 5 タブだけ）

### 6. 指摘の扱い
指摘はそのまま採用せず、コードとテストで確かめて、採否と理由を `docs/migration-progress.md`「決まったこと」に記録する。

---

## 中間レビュー（予定）
各回で作業を止め、コミット SHA・PR・変更内容・テスト結果・既知の問題・未検証の項目をここに書く。
- Phase 5 完了後（全機能の MVVM 化）: 未作成
- Phase 6 完了後（自動更新・同期）: 未作成
- Phase 10 完了後（全実装・検証）: 未作成
