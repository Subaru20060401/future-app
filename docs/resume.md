# 作業の再開（自律的な完遂・2026-12-23〜）

会話が切れたら、これを最初に読む。詳しい記録は `docs/migration-progress.md`。

## 進め方（本人の依頼、2026-12-23）
- Phase 10 の完了まで自律的に進める。GPT の独立レビューは最後に 1 回だけ。段階の終わりでは止まらない
- 止まるのは: 完了・**週間の使用量が 80%**（週がリセットされても、本人の指示があるまで再開しない）・本人にしか決められないこと・安全に続けられない問題
- **禁止**: main への push・マージ・公開、下書き PR のマージ、公開履歴の書き換え、本人の実データの使用、個人情報のコミット、追加の課金
- 優先: 既存データの保護 → お金の計算 → 信頼性 → 設計 → UI → 性能 → 速さ

## 位置
- ブランチ `claude/zen-heisenberg-xq1194`・下書き PR https://github.com/Subaru20060401/future-app/pull/4 ・公開中の版 `58d564a`
- 完了: Phase 0〜5、GPT の指摘 R1〜R5、勤務先の退職済み、6a 複数タブの排他、6b ドライブの判定（版の ID・系譜・中身）、6c Gmail に変化がなければ保存しない、6d 自動の更新・同期（SyncCoordinator。独立レビューの指摘も修正済み）、7a 定期の終了月、7b 自由に使える金額、7c 見込みが変わった理由、7d 元に戻す、7e 支出シミュレーション（あわせて、締め日を過ぎた分割の初回が 1 か月早かったのを修正）、7f ホームの並びと表示、7g 動作の記録、7h バックアップの案内
- **作業中: Phase 8（UI/UX 全面改善）**
- 未完了: 8 UI/UX → 9 性能・総合テスト → 10 最終レビュー

## 次に行うこと
Phase 8。デザインの決まりは `docs/design-system.md`・`docs/architecture-plan.md` §10。全画面の写真は
`flutter test test/screenshots/capture_test.dart --update-goldens --dart-define=CAPTURE=<名前>`

## 再開時に読むもの
`CLAUDE.md` → この文書 → `git status`・`git log -5` → `docs/migration-progress.md` の最後の章 → 作業中の Phase の設計

## 確かめ方
- `flutter test` を UTC と `TZ=Asia/Tokyo` の両方で。`dart analyze lib test`（エラー・警告 0）。Web のビルド。実ブラウザ（Chromium）での起動
- 金額・保存・同期の確認を足したら、その確認を外した写しでテストが落ちることを確かめる

## 残るリスク・確かめていないこと
- 実際の Google（Gmail・ドライブ・カレンダー）との通信、実機、Chromium 以外のブラウザ、実際の銀行メールの書式、本人の実際のデータ
- 公開中の版と混ざっている間のこと（`docs/salary-month-design.md` §9、`docs/architecture-plan.md` §15 A7）
