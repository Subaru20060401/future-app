# 全面刷新の進捗（再開用）

会話・セッションが切れても続きから再開できるように、段階・完了・未完了・判断・検証結果・次の作業を書く。
再開するときは: この文書 → `git status`・`git log` → `docs/architecture-plan.md` の該当章 の順に見る。

## 基本情報
- 依頼: 2026-12-18「全面アーキテクチャ刷新・UI/UX改善・機能拡張」（Phase 0〜10）
- 開始時の main: `58d564a`（公開中の版と同じ）
- 作業ブランチ: `claude/zen-heisenberg-xq1194`（main から作り直した。**push はユーザーの許可を得てから** — 設計の Q9）
- Flutter 3.50.0 / Dart 3.14.0（`/opt/flutter-sdk/flutter/bin`）
- ⚠️ `flutter pub get` で `pubspec.lock` と `windows/flutter/generated_*` が書き換わる。ツールの再生成なのでコミットしない（`git checkout --` で戻す）

## 段階
| Phase | 状態 | メモ |
|---|---|---|
| 0 現状調査・変更前の記録 | **済み**（2026-12-18） | `docs/architecture-survey.md`・`docs/screenshots/before/` |
| 1 設計・状態管理の選定・移行計画 | **済み・レビュー待ち** | `docs/architecture-plan.md`・`design-system.md`・`testing-strategy.md`・`review-handoff.md` |
| 2 テストと CI | 未着手 | GPT の設計レビューとユーザーの回答のあとに始める |
| 3 メールから予定の削除 | 未着手 | |
| 4 データ・Domain・保存・同期の整理 | 未着手 | |
| 5 全機能の MVVM 化 | 未着手 | |
| 6 自動更新・同期 | 未着手 | |
| 7 新機能 | 未着手 | |
| 8 デザインシステム・全画面 | 未着手 | |
| 9 性能・総合テスト | 未着手 | |
| 10 最終レビュー・文書 | 未着手 | |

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

## 決まったこと
- （ユーザーの回答待ち。`docs/architecture-plan.md` §13 の Q1〜Q12）

## 次の作業
1. GPT の設計レビューの結果とユーザーの回答を受け取る。指摘はコードとテストで確かめ、採否と理由をこの文書に記録する
2. Phase 2 を始める（`docs/testing-strategy.md` §4 の CI、時計の固定、依存の向きのテストの枠）
