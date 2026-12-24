# ポケットメイド — AI エージェント・レビュー担当への案内

シフト管理と家計予測の Flutter アプリ（Web 版が主。サーバー・DB は無い）。**決まりの正本は [`CLAUDE.md`](CLAUDE.md)**。
作業・レビューの前に必ず読む（ここには要点だけを書き、同じ内容を二重に持たない）。やりとり・コメント・コミットは日本語。

## してはいけないこと
- `main` への push・マージ（GitHub Actions が **本番へ自動で公開する**）。公開履歴の書き換え
- 実際の家計データ・メールアドレス・トークンのコミット（公開リポジトリ）
- テストを通すためだけの期待値の変更・テストの削除。金額の計算を変えたら、手計算の期待値のテストを足す
- 既にある記録を推測で書き換えること（分からないものは本人に聞く画面を出す）

## 層と依存の向き（`test/architecture_test.dart` が検査する）
```
lib/ui/features/<機能>/widgets      画面。値を出すだけ（計算しない・lib/app を import しない）
lib/ui/features/<機能>/view_models  Riverpod の ViewModel（不変の状態。material を import しない）
lib/app                             部品の組み立て（HouseholdSession）・Riverpod の結線・同期の段取り
lib/data                            保存（stores）・Repository の実装・外部サービス
lib/domain                          型・計算・規則（dart:* と lib/domain だけ。DateTime.now() を読まない）
```
家計データを変えるのは Repository の取引（`HouseholdStore.transact`）だけ。予想の式は `ForecastEngine` の 1 か所。

## 確かめ方
```bash
flutter pub get
dart analyze lib test
flutter test                       # UTC
TZ=Asia/Tokyo flutter test         # 日本時間でも通す
flutter build web --release --base-href /future-app/
```
Flutter を動かすと `pubspec.lock`・`windows/` が書き換わることがある（`git checkout -- pubspec.lock windows/` で戻す）。

## 文書
| 知りたいこと | 読むもの |
|---|---|
| 壊してはいけない決まり | `CLAUDE.md` |
| 刷新の経緯・判断・見つけた不具合 | `docs/migration-progress.md` |
| 設計と理由 | `docs/architecture-plan.md`・`docs/salary-month-design.md`・`docs/phase6-risks.md` |
| 見た目の決まり | `docs/design-system.md` |
| テストの方針 | `docs/testing-strategy.md` |
| レビューの依頼と過去の指摘 | `docs/review-handoff.md` |
| 未対応の課題 | `docs/handoff.md` |
