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

## 第 2 回: Phase 5 完了後の中間レビュー（2026-12-23）— **レビュー済み（指摘は下の「第 2 回・再レビュー」で修正）**

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4（ブランチ `claude/zen-heisenberg-xq1194`）
- コミット: PR の先頭（`Phase 5-8b` のコミット。AppState を外したのは 1 つ前の `595ae9a`）。比べる元は公開中の版 `58d564a`
- main へのマージ・本番公開はしていない

### 2. 変わったこと（Phase 2〜5）
| Phase | 内容 |
|---|---|
| 2 | テストの時計の固定・PR の CI（解析・テスト・Web のビルド）・依存の向きの自動検査 |
| 3 | 「メールから予定を探す」を外した（端末のデータは消さず、読み書き・書き出しの対象外） |
| 4 | 計算を `lib/domain`、保存の仕組みと Repository を `lib/data` へ。家計データを変える入口は Store の取引だけ |
| 5 | Riverpod 3（コード生成なし）と ViewModel。全画面を移し、AppState（元は 6,367 行）と provider パッケージを外した |

画面の見た目・保存キー・JSON の形・自動同期の動きは変えていない（それぞれ Phase 8・変えない・Phase 6）。
途中で見つけて直した不具合（金額・データに関わるもの）:
1. 読込の途中で保存して、残高などを空の値で書くことがあった（4-4）
2. 銀行メールの明細の取り違え・年の無い日付の年（4-5a の後）
3. 「まとめて確認」した予定支出が、予想から引かれ続けた（4-6e の後）
4. 予定を編集して日付を変えると、前の予定が残った（5-3a）
5. 記録だけの行を取り消すと残高が動いた（5-3b）
6. ドライブに保存できていないのに「保存しました」と出ることがあった（5-6c）
7. 設定の読込が遅いと、連携済みでもログインの画面が出た・画面ロックのたびに自動保存の見張りが重なった（5-7c-2）
8. カレンダーの引き落としの明細が、見出しの額と合わなかった（5-4b）
9. 画面ロックのパスワードを変える途中で保存に失敗すると、どのパスワードでも開けなくなった（5-8b）

### 3. 特に見てほしいこと
1. `lib/app/household_session.dart`: 読込・取り込み・保存のやり直し・鍵の手順。1 つのクラスに集めた範囲は妥当か
2. `lib/app/providers.dart` の `householdCalcProvider`: リビジョンと「今（分）」だけで作り直す。古い計算が残る経路は無いか
3. 取引の境界: 家計データが Store の取引を通らずに変わる経路は無いか（モデルは変更できるクラスのまま。4-7 の判断）
4. ViewModel の状態（不変・値の比較）で、変わったのに描き直されない項目は無いか
5. `test/support/household_harness.dart`: テストが本番の部品を確かめる形になっているか
6. Phase 6 の前提: 同期の入口（`syncGmail`・`runDriveSyncFrom`・`main.dart` の見張り）を SyncCoordinator に置き換える設計（§6）に無理は無いか

### 4. 検証の結果
| 確認 | 結果 |
|---|---|
| 全テスト（UTC・日本時間の両方） | 1,179 件成功・46 件スキップ（画面の撮影用。普段は動かさない）・失敗 0 |
| 変更前との比較（差分テスト） | 計算を移す前に記録した出力と一致（乱数の家計データ 120 件・架空のデータ。公開中の版の記録 `forecast_snapshot.json` は変えていない。乱数のほうは移す前に項目を足しただけで、その後は取り直していない） |
| `flutter analyze` | 警告・エラー 0（info 107 件。大半は material の import の移行の案内） |
| Web のリリースビルド | 成功（main.dart.js 6,443,318 バイト） |
| 実ブラウザ（Chromium・390×844） | 起動・5 つのタブ・再読み込みでアプリの例外 0 件（データは空の状態） |
| CI（PR） | `595ae9a`（5-8）まで成功。先頭のコミットの結果は PR の画面で確認 |

### 5. 既知の問題（直していない）
- Gmail の作り直しは、何も変わらなくても保存し、明細の ID も毎回変わる（Phase 6 で扱う。自動同期の前に直す）
- 端末ごとの表示・通知・自動バックアップの設定は、保存に失敗しても画面に出ない（次に開くと元の設定に戻る）
- 自動保存の見張りが、画面の通知だけでも動く・複数タブで古い内容を上書きしうる・ドライブの確認で毎回全データを読む（Phase 0 の B-3〜B-5。Phase 6）
- 給料の受け取りの取り消しは、その勤務先の受け取り済みの月をまとめて外す
- シフトの CSV の取り込みは、カレンダーへ書き出さない（以前から）
- やることの画面だけ、View から `NotificationService` を直接呼ぶ（Phase 6）
- 分割を手で足すと金利 0% で登録され、カードの金利が反映されない（以前から）
- 年間の支出に予定支出が入らない（以前から）
- 狭い画面で、Gemini の設定のエラーの文がシートの下に隠れることがある（Phase 8）

### 6. 確かめていないこと
- 実際の Google（ログイン・Gmail・ドライブ・カレンダー）との通信。作業の環境からつながらず、本人のデータも使っていない（偽物でのテストだけ）
- ログイン・連携の解除で設定を保存できなかったときの表示（Google の許可が要る経路。コードで確かめただけ）
- 実機（iOS・Android）と、Chromium 以外のブラウザ（iPhone の Safari・Chrome を含む）
- 実際の銀行メールの書式（4-5a の後の修正）・締め日が月末以外の三井 OLIVE に含まれる Amazon の明細
- 性能の比較（Phase 9 で測る）

### 7. 指摘の扱い
第 1 回と同じ。コードとテストで確かめ、採否と理由を `docs/migration-progress.md` に記録してから Phase 6 に進む。

---

## 第 2 回・再レビュー: 指摘の修正（2026-12-23）— **レビュー済み（指摘 R1〜R3 は下の「第 2 回・再々レビュー」で修正）**

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4（同じブランチ）。対象は `1e94db2`、比べる元は前回の `52b0fc7`
- 原因・再現の結果・直し方・テスト・残るリスク・いつからの問題か: `docs/migration-progress.md` の「GPT 第 2 回レビューの対応」

### 2. 特に見てほしいこと
1. `lib/domain/household/backup_format.dart`: 断る条件は十分か。以前の版の正しいバックアップを断る条件が無いか（`_laterKeys` の考え方）
2. `lib/data/stores/household_store.dart` の `_run` と `StartupPhase`: 例外・失敗のあとに、正本・`revision`・通知・保存・変更時刻がそろっているか
3. `lib/app/household_session.dart` の `load`・`_replaceAll`: 読めなかった端末からの復元が途中で止まっても、元の値を失わないか
4. `lib/data/repositories/balance_repository_local.dart`: 二重の入金を断る条件と、同じ金額の別の入金を受け取れる条件
5. 端末の値を厳しく読むようにした判断（読めない値が 1 つでもあれば起動を失敗にし、復元・診断の画面を出す）

### 3. 検証の結果
| 確認 | 結果 |
|---|---|
| GPT の再現テスト（`test/gpt_phase5_test.dart`） | 直す前 6 件失敗 → 直した後 6 件成功 |
| 全テスト（UTC・日本時間の両方） | 1,302 件成功・46 件スキップ（画面の撮影用。普段は動かさない）・失敗 0 |
| 変更前との比較（差分テスト） | 一致（乱数の家計データ 120 件・架空のデータ。計算の記録は変えていない） |
| 守りを外してテストが落ちるか | 27 か所すべてで落ちる（1 か所はテストを足してから） |
| `flutter analyze` | 警告・エラー 0（info 113 件。増えた 6 件は新しいテストのもの） |
| Web のリリースビルド | 成功（main.dart.js 6,488,430 バイト） |
| 実ブラウザ（Chromium・390×844） | 起動・5 つのタブ・再読み込みでアプリの例外 0 件。読めない明細を置いて開くと失敗の画面が出て、端末の値は 1 つも変わらず、値を直して開き直すと残高が残っていた（架空のデータ） |
| CI（PR） | 先頭のコミットの結果は PR の画面で確認（Linux の全テスト・解析・ビルドと、Windows の検査） |

### 4. 直していないこと（Phase 6 以降）
第 2 回の「5. 既知の問題」のうち、給料の取り消しと分割の金利を除いたもの。確かめていないことも第 2 回の「6」と同じ
（実際の Google との通信・実機・Chromium 以外のブラウザ・実際の銀行メールの書式）。

---

## 第 2 回・再々レビュー: R1〜R3 の修正（2026-12-23）— **レビュー済み（R1〜R3 は合格。新しい指摘 R4・R5 は下）**

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4（同じブランチ）。比べる元は前回の `1e94db2`
- 原因・再現の結果・直し方・期待値を変えたテストと理由・残るリスク: `docs/migration-progress.md` の「GPT 再レビューの対応（R1〜R3）」
- ⚠️ 再現テスト `gpt_phase5_recheck_test.dart` は添付が届かず、書かれていた手順から組み立てたもの。元のファイルでも確かめてほしい

### 2. 特に見てほしいこと
1. `lib/app/household_session.dart` の `importJson`・`importFromDrive`・`_replaceAll`: 復元とドライブからの取り込みで、変更時刻と同期の記録が正しいか
2. `lib/data/repositories/balance_repository_local.dart`: 「見ていた内容のままか」の確認に抜けが無いか。正しい操作を断る条件が無いか
3. `lib/domain/household/backup_format.dart` の値の範囲: 以前の版が書けた値を断っていないか（根拠の表は migration-progress）
4. 給料日が隣の月にずれる勤務先の「受け取り済み」の印（直していない既知の不具合）を、どう移すのがよいか

### 3. 検証の結果
| 確認 | 結果 |
|---|---|
| 再現テスト 5 件 | 直す前 5 件失敗 → 直した後 5 件成功 |
| 全テスト（UTC・日本時間の両方） | 1,369 件成功・46 件スキップ（画面の撮影用。普段は動かさない）・失敗 0 |
| 計算の記録（変更前との比較） | 一致（記録は変えていない） |
| 確認を外してテストが落ちるか | 44 か所中 43 か所でテストが落ち、1 か所はコンパイルが通らない（1 か所はテストを足してから） |
| `flutter analyze` | 警告・エラー 0（info 117 件。前回は 113 件） |
| Web のリリースビルド | 成功（main.dart.js 6,494,900 バイト） |
| 実ブラウザ（Chromium・390×844、架空のデータ） | 起動・5 つのタブ・再読み込みでアプリの例外 0 件。読めない明細を置いて開くと失敗の画面が出て、端末の値は変わらず、値を直して開き直すと残高が残っていた。Google のログインの読み込みは、作業の環境から google.com につながらないので失敗する |
| CI（PR） | 先頭のコミットの結果は PR の画面で確認（Linux の全テスト・解析・ビルドと、Windows の検査） |

### 4. 直していないこと・確かめていないこと
- 以前からの不具合 2 つ（給料日が隣の月にずれると次の給料が受け取れない・消した勤務先が作り直される）。詳しくは migration-progress
- Phase 6 以降に送ったものと、確かめていないこと（実際の Google との通信・実機・Chromium 以外のブラウザ・実際の銀行メールの書式）は
  第 2 回の「5」「6」と同じ。本人の実際のバックアップが新しい検査を通るかも確かめていない（個人のデータなので開いていない）

---

## 第 2 回・4 度目: R5 の修正と、R4 の設計（2026-12-23）— **R4 は本人の承認を受けて実装した（下の 5 度目）**

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4（同じブランチ）。比べる元は前回の `49ed57b`
- 原因・直し方・期待値を変えたテストと理由: `docs/migration-progress.md` の「GPT 再々レビューの対応（R4・R5）」
- ⚠️ `gpt_49ed_test.dart` は添付が届かず、書かれていた手順から組み立てた。元のファイルでも確かめてほしい

### 2. 見てほしいこと
1. **R4 の移行の設計**（`docs/salary-month-design.md`。本番のコードは未変更）: §4 の旧記録の決め方に、間違った月に決めてしまう場合が無いか。
   分からない記録を「両方とも受け取り済み」のまま残して聞く、という扱いでよいか
2. **R5 の実装**: `lib/domain/rules/value_limits.dart`（画面の範囲）が `backup_format.dart`（取り込みの範囲）に必ず含まれているか。
   `household_store.dart` の `_run` の最後の守りが、正しい編集を断らないか
3. **勤務先を退職済みにする提案**（`docs/workplace-archive-proposal.md`。未実装）
4. **Phase 6 の前に直す 4 つの問題と順番**（`docs/phase6-risks.md`。未修正）

### 3. 検証の結果
| 確認 | 結果 |
|---|---|
| R5 の再現（金利 1,000,001% のローン） | 画面が理由を出して断る。以前の版で入った端末でも、読込・書き出し・取り込み・再起動ができる |
| R4 の再現テスト | 12 件（指摘の 3 つ＋関係する 4 つの現れ方）。いまの版で 12 件とも落ちる → skip で入れた。月をまたがない 2 件は成功 |
| 全テスト（UTC・日本時間の両方） | 1,436 件成功・失敗 0。スキップ 64 件（画面の撮影用 46、R4 の承認待ち 12、`known_risks_test` 6） |
| 計算の記録（変更前との比較） | 一致（記録は変えていない） |
| 確認を 1 つずつ外してテストが落ちるか | 76 か所。74 か所で落ち、1 か所はテストが終わらなくなり、1 か所はコンパイルが通らない（最初の回にすり抜けた 3 か所はテストを足した） |
| `flutter analyze` | 警告・エラー 0（info 120 件。前回は 117 件） |
| Web のリリースビルド | 成功（main.dart.js 6,502,306 バイト） |
| 実ブラウザ（Chromium・390×844、架空のデータ） | 起動・5 つのタブ・再読み込みでアプリの例外 0 件。読めない保存データでの失敗の画面と復旧も確認。google.com には作業の環境からつながらない |
| CI（PR） | 先頭のコミットの結果は PR の画面で確認（Linux の全テスト・解析・ビルドと、Windows の検査） |

### 4. 直していないこと・確かめていないこと
- 直していない（判断待ち）: R4、勤務先の削除、Phase 6 のリスク 4 つ。再現テストはどれも skip で入っている
  （`flutter test --run-skipped test/salary_pay_month_test.dart test/known_risks_test.dart` で落ちる）
- 確かめていない: 実際の Google との通信・実機・Chromium 以外のブラウザ・実際の銀行メールの書式・本人の実際のバックアップ（個人のデータなので開いていない）

---

## 第 2 回・5 度目: R4 の実装（2026-12-23）— **確認待ち（作業は止めている）**

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4（同じブランチ）。比べる元は前回の `4f3cd84`
- 設計と、実装で設計から変えたところ: `docs/salary-month-design.md`（§10）
- 期待値を変えたテストと理由: `docs/migration-progress.md` の「R4 の実装」

### 2. 見てほしいこと
1. **移行の決め方**（`lib/domain/income/salary_records.dart` の `_OldRecord`）: 受け取った給料を未受け取りに戻す・受け取っていない給料を
   受け取り済みと決めてしまう場合が無いか。特に、端末の変更時刻を証拠に使わないと変えた判断
2. **公開中の版との行き来**: `paidSalaryKeys` の写しだけが増えた・減ったときの扱い（減ったら未受け取りに戻さず聞く）
3. **受け取りと取り消し**（`balance_repository_local.dart` の `_payableSalary`・`_dueSalary`・`_undoSalary`・`_oldEntryReceipt`）:
   二重に足す・本人が直した実給料を上書きする経路が無いか
4. **画面で決めつけていないか**: 候補が 1 つに決まらない入金は、選ぶまで反映できない

### 3. 検証の結果
| 確認 | 結果 |
|---|---|
| R4 の再現テスト 12 件 | 直す前は 12 件とも失敗 → 期待する金額・日付を変えずに全部成功（skip を外した） |
| 移行・画面の新しいテスト | 規則（`domain/salary_records_test`）・起動と取り込みと保存の失敗（`salary_migration_test`）・画面（`salary_dialogs_test`）・日付（`domain/paydays_test`） |
| 月をまたがない設定で、以前の計算と同じか | 乱数の設定・シフト 400 通りで一致（以前の計算をテストの中に残して比べる） |
| 計算の記録（変更前との比較） | 120 件のうち 25 件で、給料日まわりの 1 項目だけ変わった。理由は設計 §10。予想・確認待ち・合計は一致 |
| 全テスト（UTC・日本時間の両方） | 1,516 件成功・失敗 0。スキップ 52 件（画面の撮影用 46、`known_risks_test` 6） |
| 確認を 1 つずつ外してテストが落ちるか | 今回足した確認 43 か所。42 か所で落ちた（最初の回にすり抜けた 4 か所はテストを足した）。残る 1 か所はカレンダーの同じ給料日を 2 回見る変更で、2 回目は何もしないので結果が変わらない |
| `flutter analyze` | 警告・エラー 0（info 121 件。前回は 120 件） |
| Web のリリースビルド | 成功（main.dart.js 6,543,262 バイト） |
| 実ブラウザ（Chromium・390×844、架空のデータ） | 起動・5 つのタブ・再読み込みでアプリの例外 0 件。以前の版のデータ（どの給料か分からない記録）を入れて開くと、記録だけが新しい形で保存され、変更時刻は変わらない。google.com には作業の環境からつながらない |
| CI（PR） | 先頭のコミットの結果は PR の画面で確認（Linux の全テスト・解析・ビルドと、Windows の検査） |

### 4. 直していないこと・確かめていないこと
- 直していない（回答待ち）: 勤務先の削除（退職済みの提案）、Phase 6 の前に直す 4 つの問題。再現テスト 6 件は skip（`known_risks_test`）
- 確かめていない: 実際の Google との通信・実機・Chromium 以外のブラウザ・実際の銀行メールの書式・本人の実際のバックアップ
  （個人のデータなので開いていない。何件が「どの給料か分からない」になるかも分からない）

---

## 最終レビュー: 全工程の完了後（2026-12-24〜）— **レビュー済み（指摘 F1〜F9 は下の「最終レビューの指摘の修正」で直した）**

2026-12-23 に本人が方針を変え、Phase 6 以降の中間レビューは行わず、最後に 1 回まとめて見てもらうことになった。

### 1. 対象
- 下書き PR: https://github.com/Subaru20060401/future-app/pull/4 の先頭のコミット。比べる元は公開中の版 `58d564a`（前回見てもらったのは R4 の実装まで）
- 読む順: `AGENTS.md` → `CLAUDE.md` → `docs/migration-progress.md`（Phase 6 の記録から後ろ）→ 下の表のコード
- main へのマージ・本番公開はしていない

### 2. とくに見てほしい所（間違うとデータか金額が静かに壊れる順）
| 何 | コード | テスト |
|---|---|---|
| 複数タブ: 古い内容で上書きしないか・止まったタブから戻れるか | `lib/data/stores/tab_coordinator.dart`・`household_store.dart` | `tabs_test` |
| ドライブ: 時計のずれ・別の端末・途中の失敗で、黙って上書きしないか | `lib/domain/sync/drive_lineage.dart`・`lib/app/sync/drive_sync.dart` | `drive_lineage_test`・`drive_push_pull_test` |
| 自動の同期: 二重に走る・止まらない・編集中に入れ替わる・勝手にページを移動する | `lib/app/sync/sync_coordinator.dart` | `app/sync_coordinator_test` |
| 元に戻す: 別の変更を巻き込まないか・残高と履歴がずれないか | `lib/app/undo.dart`・`lib/domain/household/household_change.dart` | `undo_operations_test`・`domain/household_change_test` |
| 自由に使える金額・最低残高（同じ日は出金が先） | `lib/domain/forecast/forecast_engine.dart`・`forecast.dart` | `free_to_spend_test` |
| 見込みが変わった理由（合計が月末の差と一致するか） | `lib/domain/forecast/forecast_change.dart` | `forecast_change_test` |
| 月またぎ: 日付が進むだけで見込みが変わらないか | `ForecastEngine.forecastMonths` | `forecast_month_turn_test`・`forecast_pending_gaps_test` |
| 分割払いにした買い物の見分け（別の買い物を消さないか・同じ買い物を二重に数えないか） | `InstallmentSources`（`lib/domain/household/repair.dart`）・`lib/domain/gmail/reconcile.dart` | `installment_sources_test` |
| カード名を変える・まとめる（処理済みの印が外れて二重に引かないか・処理していない分が消えないか） | `renameOrMergeCard`（`card_repository_local.dart`） | `card_rename_handled_test`・`card_alias_test` |
| 口座払いのローン（同じ名前の 2 本が混ざらないか） | `ForecastEngine._drawsOf`・`accountLoanDrawsIn` | `same_name_loan_test` |
| 分割・頭金を締め日で請求の月に入れる（以前より 1 か月後になる場合がある） | `BillingRules.payMonthOf` | `installment_closing_test` |
| **予想の起点を「本人が残高を書いた日」に変えた**（残高を動かしただけで、まだ処理していない引き落としが消えていた。二重に引く組み合わせが残っていないか） | `ForecastEngine.forecastInclude`・`BalanceRepositoryLocal._balanceMoved` | `forecast_handling_invariant_test` |
| 確認待ちを処理しても月末が変わらないか（予想・確認待ち・残高の一致） | `ForecastEngine.drawBreakdownOf`・`lib/domain/pending/pending.dart` | `forecast_handling_invariant_test` |
| 予想の行を 1 つの計算の中で覚える（古い値が残らないか） | `ForecastEngine._linesMemo`・`householdCalcProvider` | `forecast_shared_calc_test` |
| 退職済みの勤務先・公開中の版との行き来 | `lib/domain/household/newer_fields.dart` ほか | `workplace_archive_test`・`domain/newer_fields_test` |

### 3. 公開中の版から、同じデータでも表示の金額が変わりうる所（意図した変更）
どれも `docs/migration-progress.md` に理由と手計算がある。レビューでは、直し方が正しいかを見てほしい。
- 締め日を過ぎてから使った分割の初回・カード払いの頭金（1 か月早く数えていた）
- 月末の休みで翌月にずれた引き落とし・残高を書いた後でまだ処理していない先月までの行（見込みから消えていた）
- 給料日が隣の月にずれるときの、給料の月と受け取り済みの扱い（R4）
- 最低残高・足りない日（同じ日は出金を先に数える）
- 残高を書いた日と時刻つきの予定の比べ方（日付だけで比べる）
- 三井OLIVE の確定に入っている Amazon・処理済みの確定・同じ請求の月の 2 通目の確定（二重に引いていた）
- 確認待ちのカードの額に、カード払いの定期を足す。カードを決めていない分割払いも確認待ちに出す
- 同じ日に同じ額の買い物が 2 件あるときの、分割払いにしていない方（消えていた）。同じ名前のローン 2 本の日付と処理済みの印
- 残高を 62 日より長く書き直していないときの、古い確認待ち（1 件処理すると残りが消えていた）・カード名を変えたあとの処理済みの請求（もう一度引いていた）

- **残高を書いたあとに残高を動かした（引いた・下ろした・入金した）ときの、まだ処理していない引き落とし・入金**（動かしただけで見込みから消えていた）。
  確認待ちをためたまま使っていた場合は、公開後に見込みが下がって見える。確認待ちで処理すれば合う
- 「記録のみ」・引落確定の明細は、分割払いに変えられない（二重に数えていた）。もう変えてしまったものは、見分けられないので直していない
- 繰り返しシフトの、時給が変わる日より後の時給（これから足すものだけ）

乱数の家計データ 300 件を両方の版に取り込ませて比べ、違いが全部この一覧のどれかだと確かめた（`docs/migration-progress.md` の 10-2）。
2 回目のレビューの修正を入れたあとの版でも同じ 300 件で比べた（10-5）。修正の前と月末の見込みが変わったのは 241 件で、起点を元に戻すと 300 件とも
修正の前と一致する（＝違いは全部、上の「残高を動かしたときの、まだ処理していないもの」による。この 300 件は、残高を書いたあとに動かした家計を
多く作ってあるので件数が多い）。支出・収入・確認待ちの一覧は、修正の前と 1 件も変わっていない。

### 4. 確かめていないこと
実機（iPhone・Android・Mac）、Chromium 以外のブラウザ、本物の Google との通信、実際の銀行メールの書式、本人の実際のデータ
（個人のデータなので開いていない。R4 の「どの給料か分からない記録」が何件出るかも分からない）。

### 5. Claude の側で済ませた独立レビュー
実装の経緯を知らないサブエージェントに 2 回見てもらい、20 件（6 + 14）とも再現して直した（`docs/migration-progress.md` の 10-3・10-5）。
テストは全部通っていたのに見つかったものばかりなので、**「テストが通っている」以外の所**を見てほしい。とくに、操作の組み合わせと順番
（1 件処理した途中・残高を動かしたあと・名前を変えたあと）で、見込み・確認待ち・残高のどれかがずれないか。

### 6. 本人に決めてもらうこと（直していない。`docs/handoff.md`）
- 収入の「壁」の金額が古い（103 万・106 万・130 万・150 万）
- ローンの「返済開始」の月を利用月として数えている（最初の返済が 1 か月後になる）

### 7. 指摘の扱い
これまでどおり、コードとテストで確かめてから採否を決め、理由を `docs/migration-progress.md` に書く。

## 最終レビューの指摘の修正: F1〜F9（2026-12-24）— **再レビュー済み（指摘 R1〜R8 は下の「再レビューの指摘の修正」で直した）**

`3b24d7f` への指摘 9 件を全部採用して直した。そのあと独立したレビューを 2 回行い、見つかったものも直した（18 件中 17 件を採用）。
採否の表・共通の原因・Windows の失敗は `docs/migration-progress.md` の 10-6、設計は
`docs/bill-and-debit-design.md`。GPT のテスト 13 件は `test/gpt_final_test.dart` に、期待値を変えずに入れてある。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| カードの請求の組み立て（見込み・確認待ち・カレンダーが同じ一覧を使う）・あとから届いた確定の割り当て | `lib/domain/expense/card_bills.dart` | `card_settings_change_test`・`settled_payments_test` |
| 設定・名前・まとめで、処理済みの請求を動かさない（額から推定する所がある） | `lib/domain/household/bill_links.dart` | `card_settings_invariant_test` |
| 済んだ支払いを 1 回ずつ「どこで数えたか」で覚える（`settledAt`）。支払い方を変える・消す・取り消す・確定がなくなる | `lib/domain/household/commitment_changes.dart`・`lib/domain/rules/bill_link.dart` | `commitment_change_invariant_test`・`far_forecast_invariant_test`・`settled_marks_test` |
| 設定・名前を変える・まとめる前に、確定で数えた支払いを固定する | `commitment_changes.dart` の `pinConfirmedBills`・`_linkRows` | `settled_marks_test`・`far_forecast_invariant_test` |
| 公開中の版の台帳の読み替え（開いたときに 1 回だけ） | `debit_ledger.dart` の `settleOldLedger` | `settled_marks_test` の 6 |
| デビットの台帳（引いた額・なくなったメール・同じ内容の 2 件目） | `lib/domain/household/debit_ledger.dart` | `debit_ledger_invariant_test`・`mail_replacement_test` |
| 決まった支払いと利用の明細の対応 | `BillingRules._debitRows` | `debit_due_test`・`settled_payments_test`・`settled_marks_test` |
| 足した保存項目 4 つと、公開中の版との行き来 | `lib/domain/household/newer_fields.dart`・`backup_format.dart` | `domain/newer_fields_test`・`backup_import_test` |

### 2. 公開中の版から、さらに表示の金額が変わりうる所
- 「記録のみ」にしたデビットの利用を残高から引かない（引いていた）
- デビットで払う定期・ローンを、翌月の引き落としではなく、支払日に数える
- F4・F7・F9 の形のデータ
- デビットの利用のお知らせが、残高が動いた（ATM・引き落としの処理など）あとで届いていた分。公開中の版は、残高が最後に動いた日までの
  利用を「残高に入っている」とみなして、どこからも引いていなかった（公開中の版の台帳に、引いた記録が無い）。新しい版は、残高を入力した時刻から
  数えるので、**いまの残高がその分だけ下がる**（公開中の版で作った乱数のデータ 400 件のうち 1 件。手計算で新しい方が正しい）
- 公開中の版で、デビットのカードの名前から「デビット」を外してある場合（F6）: 公開中の版は、残高と請求の両方から引いている。新しい版では
  請求のカードとして 1 回だけ引く（月末は合うが、請求が落ちるまで、いまの残高はその分だけ多く見える）。カードの設定で支払い方を
  「デビット」に直すと、いまの残高も合う。クレジットのカードにまとめた場合と見分けられないので、自動では直さない

### 3. 残っている限界（分かっていて直していないもの）
- 中身と額が合わない確定は、締め日などを変えると新しい設定で数え直す。次の確定が来るまで、見込みが少なめに（安全な側に）出ることがある
- 額から推定する所は、まれに外れる。外れたときは「まだ」として確認待ちに出る側に倒してある
- クレジットの頃に引いた請求の行を、**デビットに直したあとで**取り消すと、残高は戻り、その利用はデビットの利用として数える（使った日が残高の
  入力より後なら引く。前なら、残高に入っているとみなす）。2026-12-26 に変えた。以前は、引いたままになっていた
- 三井住友の確定が来た月の Amazonマスターの分は、確定の額が三井住友の分だけと合っていても、入っているとみなす（公開中の版と同じ）
- 1 件ずつの明細のカードを、処理したあとで手で直したときは、直したとおりに数える
- 請求を処理した・確定が来たあとで、その請求の月に入った利用の明細は、別には聞かない（入っていたとみなす。締め日を直して入った月も）
- 三井住友の見込みを引き、そこから支払いを別のカードに直したあとで、Amazonマスターと合わせた確定が届くと、直した分だけ多く聞く
  ことがある（確認待ちで額を直せる）
- 毎回額の変わる定期（デビット）は、利用の明細が届いていても確認待ちで聞く
- 支出の内訳は、デビットの定期とその利用の明細を両方数える（公開中の版と同じ。残高・見込みは 1 回）
- 公開中の版のまま使っている端末でカードの名前を変えると、支払い方の設定は付いて行かない。両方の端末を新しい版にすれば起きない
- 公開中の版で起きた F4 の形のデータと、もう分割払いに変えた「記録のみ」の明細は、見分けられないので直していない

## 再レビューの指摘の修正: R1〜R8（2026-12-26）— **再レビュー済み（指摘 A〜E・S は下の「第 4 回」）**

`5461c47` への指摘 8 件を全部採用して直した。採否の表・直す前とあとの値・似た箇所で見つけたものは `docs/migration-progress.md` の 10-7、
設計は `docs/bill-and-debit-design.md` §9。GPT のテスト 58 件は `test/gpt_recheck_test.dart`・`gpt_methods_test.dart`・`gpt_migration_test.dart`
（と `legacy_mock.json`）に、期待値を変えずに入れてある。直したあとに独立レビュー 2 回と乱数のテストで見つけたものは、設計の §9-9（V1〜V7 と 12 種類）と
§9-10（9 件と 13 種類）。メールの消失と関係なく起きていたもの、公開中の版にもあるものを含む。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| メールがなくなっても残す明細・なくなった明細の覚え書き・戻ったときの数え直し | `lib/domain/household/row_changes.dart` | `row_identity_test`・`mail_loss_invariant_test` |
| メールがなくなっている間に、支払い方・カードの設定・名前・処理の状態を変えるとき（元に戻してから変え、もう一度なくす） | `row_changes.dart` の `withLostRows`・`_lostRows` | `lost_rows_test`・`mail_loss_invariant_test` の ⑨ |
| 確定の額とぴったり合っていた請求の中身が増減しても、残りは払ったまま（メールがなくならなくても起きていた） | `commitment_changes.dart` の `keepCounted`・`row_changes.dart` の `changeContents`・`CardBills.isExplained` | `settled_marks_test` の最後の組（20 件） |
| 確定 1 通の一部だけが済んでいるときに、中身・設定・確定が変わる（2 回目の独立レビューの 9 件） | `commitment_changes.dart` の `_keepPaidParts`・`_releaseGone`・`_keepAmazonOpen`、`CardBills.includesMoved` | `partly_paid_bills_test` |
| デビットのカードを請求のあるカードに直したとき（引いてあった利用を、もう引いた請求に紛れさせない） | `bill_links.dart` の `_changeCardType`・`_keepAmazonOpen` | `partly_paid_bills_test` の最後の組・`far_forecast_invariant_test` |
| 引き落とし日を直したとき、来ている確定が何月の請求か | `bill_links.dart` の `pinRowMonths` | 同じ |
| なくなった明細を戻して変えている途中で、来ている確定の行き先を動かさない | `commitment_changes.dart` の `holdPlacedRows` | 同じ・`mail_loss_invariant_test` の ⑪ |
| 同じ月に 2 件ある請求で、済んだ確定がどちらのものか | `commitment_changes.dart` の `linkPlacedRows`・`linkMonthRows` | `settled_marks_test`・`lost_rows_test` |
| 三井住友の確定に、**確定のあとで Amazonマスターに直した分**が入っているか（もともとの Amazonマスターの分は、いつも入っているとみなす） | `CardBills` の `_placeLateRows`・`_amazonNotInSmbc`・`isAccounted` | `settled_marks_test` |
| 確定 1 通を、どの処理が何円分済ませたか（読む側） | `CardBills.paymentsOf`・`_settleLateRows`・`paidByEstimate` | `row_identity_test`・`gpt_recheck_test` の B・C |
| 同（書く側・取り消し） | `balance_repository_local.dart` の `_markDrawHandled`・`commitment_changes.dart` の `reopenDraw` | 同じ |
| 同じ取引かの判定（メールの ID が先） | `lib/domain/gmail/reconcile.dart` の `isOwn`・`order` | `row_identity_test` の R5・R6 |
| クレジットの頃の請求で数えた利用（台帳に載せない） | `bill_links.dart` の `_placesInBills`・`_countInBills`、`BillingRules.isCountedInBill` | `row_identity_test` の R2・`debit_ledger_invariant_test` |
| 以前の版のデータを請求とつなぐ条件（決まらなければ知らせるだけ） | `linkGoneDraws`・`lib/domain/pending/gone_draws.dart` | `row_identity_test` の最後の組・`gpt_migration_test`・`draw_reflection_test` |
| 足した保存項目 3 つ（書き出しの形式 5） | `lib/domain/rules/row_records.dart`・`backup_format.dart` | `backup_import_test`・`domain/household_codec_test` |

### 2. `5461c47` から、同じデータでも表示の金額が変わりうる所（意図した変更）
- 引いた確定のメールがもう無いデータ: まだの候補がちょうど 1 つで額も合うなら、その請求を聞かなくなり、月末の見込みがその分だけ増える
- 三井住友の請求が 2 件ある月・三井住友の分だけで確定とちょうど合う月に、**確定が来たあとで Amazonマスターに直した（まとめた）支払い**があるデータ:
  その支払いを、別に聞くようになる（確定に入っているとみなして、どこからも引いていなかった）。
  ⚠️ もともとの Amazonマスターの請求は、額がちょうど合っていても、確定に入っているとみなす（上の「F1〜F9」の 3。公開中の版から同じ）。
  2026-12-26 までは、この限定を書いていなかった（GPT 第 4 回レビュー S）
- 残高を動かしていないとき、デビットの利用のメールを捨てても、いまの残高が戻らない（以前は戻っていた。間違いなら、明細を消せば戻る）
- 三井住友の分だけを見込みで引いたあとで、Amazonマスターと合わせた確定が届いているデータ: 残りの額を聞くようになる（請求が 2 件ある月に消えていた）

### 3. 決めてもらいたいこと
カード会社の「請求予定」のメールは、いまは引き落とし日の利用としても数えていて、銀行の確定が届くまで、翌月の請求に足される（V7。公開中の版からある
動き）。請求予定をどう使うかの仕様なので、今回は変えていない。

### 4. 残っている限界
`docs/bill-and-debit-design.md` §9-7 と、上の F1〜F9 の節の 3。

## 第 4 回レビューの指摘の修正: A〜E・S（2026-12-26〜27）— **確認してほしいところ**

`e826ef9` への指摘を、A〜E は全部採用して直した。S は文書の誤りだったので、説明を実装に合わせた。採否の表・公開中の版と直す前とあとの値は
`docs/migration-progress.md` の 10-8、設計は `docs/bill-and-debit-design.md` §10。
独自テスト 121 件は `test/gpt4/` に入れた（117 件は入力も期待値も元のまま。変えた 4 件は、理由を期待値の横と 10-8 に書いた）。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| 以前の版が書いたデータを、いまの版の記録とそろえる順番と条件（A・D） | `lib/domain/household/older_records.dart` | `older_records_test`・`gpt4/` |
| 以前の版で変えたカードの名前・締め日・引落日・支払い方を、変える前に戻して、いまの版の手順で変え直す（控えがあるとき） | `older_card_replay.dart` の `RenamesSince` | `older_card_names_test`・`older_card_names_invariant_test` |
| 控えのあとで以前の版が付けた印が、どの支払いのものか。ありえた中身を全部挙げて、引いた額と合うものを選ぶ。どちらとも言えなければ、済みにせず聞く | `older_card_marks.dart` の `LaterMarks` | `older_card_sequence_test`（順番ごとの手計算 146 件。`e826ef9` では 112 件が失敗する） |
| **いまの版だけで起きていたもの**: 確定の額が中身と数円〜数百円ずれているときに、締め日・カード・名前を変えると、引いた分をもう一度引く・まだの分が消える。基準の表は設計 §4 | `card_bills.dart` の `countsAll`・`counts`・`excludes`・`mayInclude`・`isNearly`、`bill_links.dart` の `_Keeper`・`isNewName`、`commitment_changes.dart` の `keepCounted` | `card_settings_change_test`（44 件。`e826ef9` では 16 件が失敗する） |
| **いまの版だけで起きていたもの**: 中身の分からない確定が来ているカードに、まだの支払いを間違えて移して・締め日を間違えて直して、**すぐ戻すと消える**。どの請求に入れてあったかを記録する形にした（`chargeLinks` の `e:年月:支払い`） | `bill_link.dart` の `enteredRef`、`card_bills.dart` の `isEntered`・`_isOver`、`commitment_changes.dart` の `askSeparately`・`_noteLeft`、`bill_links.dart` の `_Keeper`・`_noteDrawnAmazon` | `put_back_test`（手計算 51 件。`e826ef9` では 33 件が失敗する）・`round_trip_invariant_test`（乱数） |
| **三井住友の確定が 2 通ある月・Amazonマスターの請求が 2 件ある月**に、まだの家賃などが消える・引いた分をもう一度引く。Amazonマスターの請求がどの確定に入っているかを 1 か所で 1 回だけ決め、入っていないと決めたら書く形にした（`chargeLinks` の `n:確定`） | `card_bills.dart` の `_amazonInSmbc`・`_amazonIn`・`wholeOf`・`apartOf`・`CardBill.coveredBy`、`commitment_changes.dart` の `noteApart`・`dropApart` | `amazon_in_smbc_test`（手計算 144 件。`e826ef9` では 79 件が失敗する）・`put_back_combined_test` |
| **三井住友と Amazonマスターの片方だけ引いてある月**に、動かす・まとめる・支払い方を直す・取り消すと、もう一度聞く・まだの分が消える（7 回目の独立レビュー） | `card_bills.dart` の `_drawnAndMoved`・`_amazonInSmbc`、`commitment_changes.dart` の `_pinCounted`・`_chargedElsewhere`、`bill_links.dart` の `_noteDrawnAmazon`、`settled_marks.dart` の `reducePayer` | `amazon_drawn_test`（手計算 146 件。`e826ef9` では 43 件が失敗する） |
| 以前の版で届いたメールの明細を、やり直す前に、まとめる前のカードに置く | `older_records.dart` の `_receiverOf`・`older_card_replay.dart` の `_placeNewRows` | `older_card_sequence_test` |
| **まとめる操作の総当たりで見つけた、いまの版だけで起きる 2 件**: 三井住友の確定に Amazonマスターの分が入っているとみなす条件 | `bill_links.dart` の `_isSameBill`・`card_bills.dart` の `_amazonNotInSmbc` | `card_merge_matrix_test` |
| 控えが無いとき、引いた額から請求の中身を分ける基準（`_Plan`・`closestUnits`・`_onlyRenamed`）。決まらなければ聞く（`unsureDraws`） | `older_card_names.dart` の `joinOlderNames` | 同じ |
| 明細のカードは、もう自分が付けた名前なので、別名をもう一度引かない（前の名前の使い回し） | `reconcile.dart` の `isResolved`・`card_rename.dart` | `card_alias_test` |
| 以前の版が捨てる記録の控え（中身・置き場所・読める条件） | `kept_records.dart`・`household_codec.dart` の `_values`・`_WithKept` | `domain/kept_records_test` |
| どの版が書いたかの判定（端末の保存の印） | `kept_records.dart` の `writerMarkOf`・`isWrittenByThis` | 同じ |
| 控えを、中身の比較・画面・「元に戻す」に入れない | `withoutKeptRecords`・`drive_sync.dart` の `_hashOf` | `data/content_hash_test`・`drive_lineage_test`・`household_diff_test` |
| 請求の通知を買い物として照合しない（B・C と、ほかの 3 か所） | `PaymentSource.isPurchase` を使っている所 | `bill_is_not_purchase_test` |
| 読めない記録を断る（E）。断りすぎて、正しいデータが読めなくならないか | `kRecordFormats`・`backup_format.dart` の `_schema`・`_storedRecords` | `domain/kept_records_test`・`backup_import_test` |

### 2. `e826ef9`・公開中の版から、同じデータでも表示の金額が変わりうる所（意図した変更）
- 公開中の版でカードの名前を変えた・まとめたデータ: 引いた請求をもう一度引かない・まだの請求が消えない（10-8 の A の行）。決まらない請求は、
  「前に引いた記録があります」と出して聞く
- 銀行の確定・請求予定と同じ日・同じ額の買い物（手入力・Amazon の注文・分割払い）: 消えない・「記録のみ」にならない。その分だけ、翌月以降の見込みが下がる
- 以前の版が「記録のみ」にした Amazon の注文のうち、同じ買い物の明細がどこにも無いもの: 数えるようになる
- 三井住友の確定を、Amazonマスターの分だけ少なく引いた記録（公開中の版のデータにもありうる）: 残りを聞くようになる
- 確定の額と中身が数円〜数百円だけ違う請求（割引・手数料）: 締め日・カード・名前を変えても、引いた分をもう一度引かない・まだの分が消えない。
  **変える操作をしたときだけ**変わる（読んだだけでは変わらない）
- 中身の分からない額のある確定が来ているカードへ、確定の額に入りきらない支払いを移した・まとめた・締め日を変えた: 別に聞く（前は消えていた）
- 三井住友の確定が 2 通ある月: Amazonマスターの分は、額の合う 1 通だけに入っているとみなす（前は、もう 1 通の額からも引いていて、まだの支払いが消えることがあった）
- 三井住友の確定が来ている月に、Amazonマスターの 2 件目以降の請求（別のカードをまとめた・付け替えた、まだの分）があるデータ: 1 件目だけで確定に
  余りが無ければ、別に聞くようになる（前は消えていた）。余りがあるときの決まりは同じ

### 3. 決めてもらいたいこと
- 請求予定のメールを、引き落とし日の利用としても数えている（V7。前回と同じ。変えていない）
- 見込みで「引く」を押した月は、その月の請求が全部済んだものとして扱う（公開中の版からの動き。変えていない）。そのあとで、確定がもっと大きい額で届いた・
  同じ月の利用を足しても、差は聞かない（例: 見込み 10,000 円を引いたあとで、確定 14,000 円が届いても、4,000 円は見込みに出ない）。差があれば聞く形に
  変えられるが、割引・手数料の数百円もそのたびに聞くことになる
- 三井住友の確定に、もともとの Amazonマスターの分はいつも入っているとみなす（S。公開中の版と同じ）。別々に落ちる契約なら、カードの設定で
  支払い方を「クレジット」にすれば別に数える

### 4. 残っている限界
`docs/bill-and-debit-design.md` §10-7 と §9-7。いちばん大きいのは、**以前の版の中だけで届いて、なくなった・置き換わった明細は、どこにも残らないので
戻せない**こと。全部の端末を同じ時期に更新し、更新したあとで以前の版から書き出したファイルを取り込まないのが安全。

## 第 5 回レビューの指摘の修正: R1〜R4（2026-12-28）— **確認してほしいところ**

`4310bd6` への指摘は、4 つとも採用して直した。値の表は `docs/migration-progress.md` の 10-9、設計は `docs/bill-and-debit-design.md` の 10-9。
独自テスト 128 件は `test/gpt5/` に入れた（入力も期待値も元のまま。128 件とも通る）。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| 控えが、同じ家計の続きか（R1）。**続きなのに使わない・よそのものなのに使う**の両方が無いか | `lib/domain/household/record_lineage.dart` の `isContinuedBy`・`household_codec.dart` の `_WithKept`・`older_records.dart` の `keptRecordsFor` | `set_aside_records_test`・`gpt5/`・`gpt4/`（D1〜D4） |
| 使わなかった控えを取っておいて、本人が選ぶ | `set_aside_records.dart`・`lib/app/set_aside.dart`・`household_session.dart` の `_read`・`_import` | `set_aside_records_test` |
| 引いた額・確定の額で説明できる中身だけを済みにする（控えが無いとき。R2・R3） | `older_card_names.dart` の `_Plan`（`_explain`・`divide`・`divideOne`） | `older_unproven_test`・`older_card_names_test` |
| 消した中身も候補に入れる（控えがあるとき。R3） | `older_card_marks.dart` の `CardChanges.addRemoved`・`older_card_replay.dart` の `_removeAgain`・`row_changes.dart` の `linkGoneDraws` | 同じ・`older_card_sequence_test` |
| ありえない部分反映の記録を断る（R4）。**正しい記録を断らないか**（0 円・払い戻し・確定の額が変わった） | `row_records.dart` の `isPossiblePayments`・`backup_format.dart` の `_impossiblePaymentAt`・`settled_marks.dart` の `fitRowPayments` | `partial_payment_records_test` |

### 2. `4310bd6` から、同じデータでも表示の金額が変わりうる所（意図した変更）
- 以前の版でカードの名前を変えた・まとめたデータ（控えが無い）: 引いた額・確定の額で説明できない残り（定期・「残高はそのまま」・確定に入りきらない分）を、
  「前に引いた記録があります」と知らせて聞く。見込みは、その分だけ下がる
- 以前の版で、別のバックアップに入れ替えた端末・よその中身になったドライブ: 前の記録を足さない（ホームで選べる）

### 3. 決めてもらいたいこと
- 差額の確認（見込みで引いたあとに、違う額の確定が届いたとき）を作るか → 作ると決まった（下）

## 第 6 回レビューの指摘の修正と、確定との差額（2026-12-28）— **再レビュー済み（指摘 G1〜G4 は下の「第 7 回」）**

`1441509` への指摘 F1〜F6 は、6 つとも採用して直した（`f4c0928`。設計 10-10）。本人の決定で、以前の版のデータでは見込みで引いた額が 1 円まで同じ請求だけを
済みとみなす（`c9fe578`）。差額の確認は、別のコミットで足した（設計と、追加条件 4 点への対応は `docs/bill-difference-proposal.md`）。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| 届いた確定に、見込みで引いた額を充てる。**同じ額を 2 通に充てない・充て忘れない** | `lib/domain/household/difference_notes.dart` の `matchEstimates`・`_Matching` | `bill_difference_test`・`bill_difference_invariant_test` |
| 充てる額は、いまある確定・引いた履歴・残高に戻した額から決め直す。決め直すのは、確定が届いた・なくなった・額が直った・請求の月が変わったとき・戻したのを取り消したときだけ | `row_changes.dart` の `changeRows`・`undoReturned` | `bill_difference_test` の「確定がなくなる・替わる・戻る間に、処理する」・`round_trip_invariant_test`・`amazon_in_smbc_test` |
| 確定がなくなっている間に、三井住友・Amazonマスターの見込みを引く（もとからの不具合 2 件。別のコミット） | `card_bills.dart` の `_settleLateRows`・`row_changes.dart` の `_payAgain` | `amazon_drawn_test` |
| 残高に入っているか分からない差額を、見込みにも一括処理にも入れない | `bill_differences.dart` の `isUnsure`・`forecast_engine.dart` の `_forecastPartOfRow`・`balance_repository_local.dart` の `_skipDraws`・`applyDraws` | 同じ・`bill_difference_screen_test` |
| 多く引いた分を戻す・取り消す順番（先に戻した行を取り消してもらう） | `noteReturned`・`undoReturned`・`undoBalanceEntry` | `bill_difference_test` の「先に、戻した行を…」・`undo_operations_test` |
| 改名・統合・公開中の版をはさんだとき | `settled_marks.dart` の `_moveDifferences`・`older_records.dart`・`kept_records.dart` | 同じ（「公開中の版で開いて、保存し直した」） |
| 済ませた額の記録を縮めない（F1・F2）・確認中に変わったら止める（F3） | `row_records.dart`・`CardBills.paymentsOf`・`lib/app/set_aside.dart` | `test/gpt6/` |

### 2. GPT の案から変えた点
- **「導入後」の始まりを、端末ごとに記録せず、決まった日（2026-12-29）にした**。端末ごとに違う時刻を書いて同期すると、更新しただけで中身が食い違う。
  既に知っている確定の ID は、案のとおり記録して同期する（`known`）
- **差額専用の ID（`diff:…`）・予想の行を作らない**。確定の「残り」として、確定（メール）の ID のまま聞く。条件 3（カード名と月だけの ID にしない）はこれで満たす

### 3. `1441509` から、同じデータでも表示の金額が変わりうる所（意図した変更）
- 見込みで引いたあとに、違う額の確定が届いた（2026-12-29 以後に受け取ったものだけ）: 足りない額を聞き、月末の見込みに入れる
- 以前の版でカードの名前を変えた・まとめたデータで、控えが無く、引いた額が請求と 1 円でも違う: 済みとせずに聞く

### 4. 残っている限界
`docs/bill-difference-proposal.md` §7・`docs/bill-and-debit-design.md` §10-10。

## 第 7 回レビューの指摘の修正: G1〜G4（2027-01-01）— **確認してほしいところ**

`2552369` への指摘 5 件は、全部採用して直した。採否と理由・変えた期待値・自分で見つけて直したものは `docs/migration-progress.md` 10-12、作りは
`docs/bill-difference-proposal.md` §2・§4。書き出しの形式は 7 のまま（公開していない。`rowPayments` の中に `settled` が増えた）。

### 1. とくに見てほしい所
| 何 | コード | テスト |
|---|---|---|
| 引いた額（事実）と、確かめた範囲を分けた。**確かめた範囲で数えるのは、請求の様子がそのときのままの間だけ** | `row_records.dart` の `SettledAs`・`settledAmounts`、`card_bills.dart` の `stateOf`・`recordedOf` | `paid_amount_test`・`domain/row_records_test` |
| 古い履歴の行のうち、引いた額・戻した額を消さない。公開中の版が消した分だけを戻す（本人が取り消した行は戻さない） | `history_rows.dart`・`record_lineage.dart` の `isContinuedBy` | `paid_amount_test`・`domain/history_rows_test` |
| 前からある明細は、メールの ID で見る。消したもの・分割にしたものとの内容の照合は、初めてのメールだけ | `reconcile.dart` の `isOwn` | `paid_amount_test` の G3・`gmail_rebuild` 系・`mail_loss_invariant_test` |
| 戻ってきただけの確定は、充て先を決め直さない・そろっていない間の姿を書き留めない | `difference_notes.dart` の `_isBack`・`commitment_changes.dart` の `_restoredBills`・`row_changes.dart` の `_splitPayments` | `bill_difference_test`「届いていた確定がなくなっている間に…」・`amazon_drawn_test`「片方だけ引いた月の確定が 2 通…」 |
| 打った額でも、見せた額のままかを確かめる。分からない差額は、保存の側でも一括から外す | `balance_repository_local.dart` の `_seenDraw`・`applyDraws` | `stale_screen_test`・`paid_amount_test` の G2b・G4 |

| 充てる額は、いつも実際に引いた額（戻した分・ほかの確定に充てた分を除く）まで。取り消しは、履歴の行と印を一緒に消す | `card_bills.dart` の `_settleLateRows`・`_usedByOthers`・`_returnedOf`、`difference_notes.dart` の `_findPayers`・`_countReturned`、`row_changes.dart` の `_markAgain`・`_payAgain`・`_releaseGone`、`commitment_changes.dart` の `reopenDraw`・`_pinCounted` | `review_7_test`・`conservation_invariant_test` |

### 2. `2552369` から、同じデータでも表示の金額が変わりうる所（意図した変更）
- 違う額を打って引いた請求の確定が、あとで変わった・もう 1 通が届いた: 打った額で数え直して、足りない分・多い分を聞く
- 多く引いた分を残高に戻した月の、もう 1 通の確定: 戻した分だけ少なく聞いていたのを、全額聞く
- 見込みで引いた月の確定 2 通のうち、1 通のメールがなくなった: 残った 1 通の足りない分を聞く（前は全額済みにしていた）
- 履歴が 300 件を超えている家計: 前は消えていた、済んだ支払いの行が残る（一覧に出る行が増える。残高・見込みは変わらない）

### 3. 残っている限界
`docs/bill-difference-proposal.md` §7。
