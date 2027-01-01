# デザインシステム（2026-12-24・Phase 8 で実装した形）

変更前の画面は `docs/screenshots/before/`。撮り方は `test/screenshots/capture_test.dart`。
Phase 1 の案からの変更と理由は §6。

## 1. 方針
- **画面ごとに見た目を決めない。** 色・文字・余白・角丸は `lib/ui/tokens.dart`、部品の形（ボタン・入力欄・ダイアログなど）は
  `lib/ui/theme.dart`、よく使う組み合わせは `lib/ui/components.dart`・`form_parts.dart`・`chart_parts.dart`
- 雰囲気は残す: ピンク、上から下へのやわらかいグラデーション、角の丸い白いカード、同梱の NotoSansJP
- 色だけで区別しない: 金額は +/− と言葉、状態は「確定」「見込み」「要確認」の札、カレンダーの印は形も変える
- 情報の順番: いまの残高 → 月末の見込み → 自由に使える金額 → 確認待ち → 次の引き落とし → 操作。残りは開いて見る
- 確認を減らす: 元に戻せる操作は確認なし＋「元に戻す」。戻せない操作だけ `confirmAction`

## 2. トークン（`lib/ui/tokens.dart`）
| 種類 | 値 |
|---|---|
| 主の色 | `brand` #C2185B（白い文字で 5.8）・`brandDeep`・`brandDeeper`・`brandSoft`・`brandSelected` |
| 意味の色 | `income` 緑・`expense` 赤・`warning`／`caution`／`info`（それぞれ背景つき）・`confirmed` 青・`estimated` 灰 |
| 文字 | `amountHero` 36・`amountLarge` 22・`sheetTitle` 18・`title`／`amount` 16・`body` 14・`caption` 12（12 が下限） |
| 余白 | 4・8・12・16・24・32。押せる部分は 48 以上 |
| 角丸 | 8（札）・14（ボタン・入力欄・バナー）・20（カード）・28（シート・ダイアログ） |
| 幅の上限 | 1 列の画面・入力 640、2 列にできる画面 960（PC で名前と金額が離れないように） |

- ⚠️ 文字と背景のコントラストは 4.5 以上。`test/ui/theme_test.dart` が、背景の設定 8 種類すべてで計算して確かめる。
  カードの白は少し透けるので、背景が「ナイト」のときのカードがいちばん厳しい（入金の緑は、これで見つけて濃くした）
- 全画面の文字・アイコンと、その下にある色の比は `test/ui/contrast_test.dart` が計算する（背景「レモン」「ナイト」。文字 4.5・アイコン 3）
- 背景に直接置く文字（見出し・補足・空の案内）は `BackdropColors.of(context)` の色を使う（ナイトでは明るい文字になる。カードの上では元の色）

## 3. 共通部品
| 部品 | 使いどころ |
|---|---|
| `PageList` | 画面の骨組み（幅の上限・余白・カードの間）。＋ ボタンのある画面は `bottom: 88` |
| `CardGroup`／`GroupHeader`／`PageNote` | 設定のような行のまとまり・見出し・補足 |
| `SectionCard`／`FormCard` | 見出しつきのカード・入力のカード |
| `ItemCard`／`ItemRow` | 一覧の 1 件（印・題名・札・補足・金額・操作）。カードにするか、まとまりの中の行にするか |
| `AmountRow`／`DetailRow` | 「名前 … 金額」・「名前 … 値」の 1 行 |
| `MoneyText`／`FitAmount` | 金額。符号・色・読み上げ。大きな額は縮めて全桁を出す（省略しない） |
| `Tag`／`CertaintyBadge`／`ReviewBadge` | 状態の札（文字つき） |
| `StatusBanner` | 案内・注意・失敗。狭い画面では操作を文の下に置く |
| `EmptyState`／`LoadingState` | 空（次にすること）・読み込み中（何をしているか） |
| `SheetBody`＋`showAppSheet` | 下から出るシートの中身 |
| `yenInput`・`PickField`・`MonthStepper`・`ColorChoice`・`FormErrorLine` | 入力 |
| `backdropButton` | 背景の上（アプリバーなど）に置く文字のボタンの形 |
| `confirmAction` | 実行の前の確認（戻せない・外に影響する操作だけ） |
| `showNotice` | 短い知らせ。⚠️ `SnackBar` を直接使わない（シートの後ろに隠れる）。出す場所は `lib/widgets/notice_host.dart` |
| `EntryFrame` | ログイン・画面ロックの枠 |
| `chartScale`・`chartTitles`・`chartGrid` | グラフの目盛り（きりのよい値・5 本以内・1 万円以上は「万」）。正確な額は下の一覧で読める |

⚠️ ダイアログの中で使う部品に `LayoutBuilder` を入れない（大きさを決められず例外になる）。幅は `MediaQuery` で見る。

⚠️ `Card` は中身を読み上げの 1 つのノードにまとめる。押せるものが 1 つだけだと見出しに入り、Web ではボタンが無くなる（タップは効くので気づけない）。
見出しのあるカードは `SectionCard`／`FormCard` を使う（見出し・補足・中身を分けてある）。説明の文と並べて `InkWell` を直接置くときは
`Semantics(container: true, button: true)` で包む（`test/ui/features/home_cards_semantics_test.dart`）。

## 4. 画面ごとの形
| 画面 | 形 |
|---|---|
| ホーム | 警告は並びの外で、いつも上。確認待ちは名前から書く。PC は 2 列 |
| 支払い | 5 つのタブ。合計・件数・分割の内数は別の行。明細は、名前と金額が 1 行に入れば横に並べる |
| カレンダー | 印の形と凡例。選んだ日の中身を下（PC は右）に。引き落としの詳細に、カレンダーに出していない定期があれば書く |
| やること | 未完了 → 済んだもの。期限切れ・優先は札で |
| 設定 | 用途ごとのまとまり。ふだん使わない診断・取り込み直しは「困ったとき」の中 |
| 推移・履歴 | グラフ＋月ごとの一覧。月を押すと内訳 |
| 入力 | 1 枚のカードに 1 つの話題。保存は画面のいちばん下（ダイアログは右下） |

## 5. 確かめ方
- `flutter test test/screenshots/capture_test.dart --update-goldens --dart-define=CAPTURE=<名前>` で、全画面・シート・ダイアログを
  幅 390・320・タブレット・PC、文字 1.3 倍、空・大量・マイナス、背景ナイトで撮って見る
- ⚠️ 撮影ではカードの影が黒い線に見えることがある（テストの描き方。実際のブラウザでは出ない）
- はみ出し・押せる大きさ・文言は各画面のテスト、コントラストは `test/ui/theme_test.dart`・`contrast_test.dart`、目盛りは `theme_test.dart`

## 6. 案（Phase 1）から変えたこと
- 置き場所は `lib/ui/core/` ではなく `lib/ui/`（2026-11 からある `tokens.dart`・`components.dart` を育てた。移すだけの変更は避けた）
- ボタン・入力欄の部品（`AppButton`・`AppTextField`）は作らず、`ThemeData` で全部の部品の形を決めた（標準の部品のまま書ける）
- `UndoSnackBar` は使わず、`NoticeHost` がいちばん上に出す（下から出るシートの上からでも押せる）
- 角丸は 1 段大きくした（カード 18 → 20、ボタン 12 → 14、シート 24 → 28）
- 読み込み中のスケルトンは作らなかった（端末の中の読込はすぐ終わる。通信中は前の値を出したまま、同期の印で示す）
