# 全面刷新の進捗（再開用）

会話・セッションが切れても続きから再開できるように、段階・完了・未完了・判断・検証結果・次の作業を書く。
再開するときは: この文書 → `git status`・`git log` → `docs/architecture-plan.md` の該当章 の順に見る。

## 基本情報
- 依頼: 2026-12-18「全面アーキテクチャ刷新・UI/UX改善・機能拡張」（Phase 0〜10）
- 開始時の main: `58d564a`（公開中の版と同じ）
- 作業ブランチ: `claude/zen-heisenberg-xq1194`。下書き PR: https://github.com/Subaru20060401/future-app/pull/4
  - push と下書き PR は許可済み（Q9）。段階の区切りで push し CI を確認する。**main への push・マージ・本番公開・公開履歴の書き換えは禁止**
  - GPT の中間レビューで止まる: **Phase 5 完了後・Phase 6 完了後・Phase 10 完了後**。コミット SHA・PR・変更・テスト結果・既知の問題・未検証を報告し、レビューを受けてから進む
- Flutter 3.50.0 / Dart 3.14.0（`/opt/flutter-sdk/flutter/bin`）
- ⚠️ `flutter pub get` で `pubspec.lock` と `windows/flutter/generated_*` が書き換わる。ツールの再生成なのでコミットしない（`git checkout --` で戻す）

## 段階
| Phase | 状態 | メモ |
|---|---|---|
| 0 現状調査・変更前の記録 | **済み**（2026-12-18） | `docs/architecture-survey.md`・`docs/screenshots/before/` |
| 1 設計・状態管理の選定・移行計画 | **済み**（GPT レビュー第 1 回を反映） | `docs/architecture-plan.md`・`design-system.md`・`testing-strategy.md`・`review-handoff.md` |
| 2 テストと CI | 未着手 | |
| 3 メールから予定の削除 | 未着手 | |
| 4 データ・Domain・保存・同期の整理 | 未着手 | |
| 5 全機能の MVVM 化 | 未着手 | 完了後に GPT の中間レビューで止まる |
| 6 自動更新・同期 | 未着手 | 完了後に GPT の中間レビューで止まる |
| 7 新機能 | 未着手 | |
| 8 デザインシステム・全画面 | 未着手 | |
| 9 性能・総合テスト | 未着手 | |
| 10 最終レビュー・文書 | 未着手 | 完了後に GPT のレビューで止まる |

## 変更前の検証（Phase 0）
- `flutter test`: 787 成功・2 スキップ・1 失敗（`payday_calendar_test.dart:142`、日付依存。Phase 2 で直す）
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

## 次の作業
1. Phase 2: 時計を固定しないテスト（`payday_calendar_test` ほか 36 ファイル）を直す・時計を渡さない作り方の検出、
   `.github/workflows/pr-check.yml`（デプロイしない）、依存の向きと自動検査の枠。push して CI を確かめる
2. Phase 3〜5 → GPT の中間レビューで止まる
