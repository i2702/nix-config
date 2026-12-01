---
name: apple-icon
description: >-
  画像ファイル (ロゴ、写真、スケッチ、既存アイコンなど) を元に、iOS / macOS の純正アプリ風のアイコンを
  SVG で描き起こし、PNG・AppIcon.appiconset・.icns に書き出す。目指すスタイルは iOS 27 純正アイコンの
  7 つの型 (リアル / デフォルメ / ピクトグラム / UI / 状態の可視化 / 抽象 / ロゴ) からユーザーがプロンプトで選ぶ。
  「アプリアイコンを作って」「Mac っぽいアイコンにして」「iOS 風のアイコン」「この画像からアイコン」と言われたときに使う。
---

# Apple 風アイコンの作成

入力画像から題材と配色を読み取り、ユーザーが選んだ型で 1024×1024 のアートワーク SVG を描き、
`scripts/render.py` で iOS / macOS の形状に書き出す。型の定義は `references/styles.md` にある。作業前に必ず読む。

## 1. 指定を確定する

プロンプトから次の 3 つを読み取る。

| 項目 | 値 | 未指定のとき |
|---|---|---|
| 型 | `realistic` `simplified` `pictogram` `interface` `state` `abstract` `logotype` | 下の一覧を提示して選んでもらい、返事を待つ。推測で決めない |
| 対象 | `ios` `macos` `both` | `both` |
| 出力先 | ディレクトリ | 入力画像と同じディレクトリに `<入力名>-icon/` |

型は日本語名 (「ピクトグラム型」)、番号、純正アプリ名 (「Fitness っぽく」→ `state`、「Photos 風」→ `abstract`) のどれで指定されてもよい。
純正アプリ名から型への対応は `references/styles.md` の純正例で引く。

未指定時に提示する一覧:

```
1. リアルなオブジェクト型   (Camera, Preview)            材質と反射で道具の存在感を出す
2. デフォルメされたオブジェクト型 (Calculator, Wallet, Weather) 特徴を少数の形と色に整理する
3. ピクトグラム型           (Phone, Messages, Music)     見慣れた記号を中央に置く
4. UI・インターフェース型   (Clock, Reminders, Calendar) 情報を読む面を切り出す
5. 機能・状態の可視化型     (Fitness, Find My)           進捗や検出の見え方を図案にする
6. 抽象的なグラフィック型   (Photos, Shortcuts, Journal) 形と色の重なりで多様さを表す
7. ロゴ・タイポグラフィ型   (App Store, News, TV)        文字やロゴを図形で組み直す
```

## 2. 入力画像を読む

1. Read ツールで画像を見て、題材 (何が描かれているか、ロゴなら頭文字や形) を言葉にする。
2. 配色を数値で取る。
   ```sh
   magick INPUT -resize 200x200 -colors 6 -format '%c' histogram:info:- | sort -rn | head -6
   ```
3. 選んだ型で「この題材の何を残し、何を捨てるか」を 1〜2 文で決め、ユーザーに伝えてから描く。
   例: 「pictogram 型なので、ロゴのカップの輪郭だけを白の記号にし、湯気と文字は捨てる」

## 3. アートワーク SVG を描く

`<出力先>/artwork.svg` に書く。

- `viewBox="0 0 1024 1024"` `width="1024" height="1024"`。背景を 1024 全面に塗る (角丸・余白・影は描かない。`render.py` が付ける)。
- 主要な形は中央の直径 約 820 の円の内側に収める。角丸マスクで四隅が削られるため。記号的な型 (pictogram, logotype) は外接矩形 50〜60% を目安にする。
- 純正らしさの共通項:
  - 背景は上が明るく下が暗い、浅い線形グラデーション (明度差 5〜15%)。真っ平らな単色も可。
  - 前景は白か、背景と色相を揃えた明るい色。ごく弱い下向きの影 (`feDropShadow dy` 8〜16、不透明度 0.15〜0.25) で背景から浮かせる。
  - 輪郭線 (stroke) で囲まない。形は塗りで作る。線を使う場合は端を `round` にする。
  - 色数は背景 + 前景で 2〜4 色。`realistic` と `abstract` だけは例外的に増やしてよい。
- 文字は `<text>` を使わない。図形かパスで作る。
- 入力画像そのものを使う場合 (`realistic` で写真を使うなど) は `<image href="相対パス">` で参照してよい。`render.py` が data URI に埋め込む。

## 4. 書き出して確認する

```sh
python3 ~/.claude/skills/apple-icon/scripts/render.py <出力先>/artwork.svg <出力先> --target <ios|macos|both>
```

出力:

| ファイル | 内容 |
|---|---|
| `ios-1024.png` | iOS の本番画像。正方形・不透明 (角丸はシステムが掛ける) |
| `ios-preview.png` | 角丸マスクを掛けた確認用 |
| `macos-1024.png` | macOS の本番画像。1024 キャンバスに 824 の角丸形状 + 影 |
| `sheet.png` | 明暗の背景に 180/120/60/32px で並べた確認シート |

`sheet.png` を Read で見て、次を確認する。満たさなければ SVG を直して書き出し直す。

- 60px と 32px で題材が判別できるか。細部が潰れていたら線を太くするか、要素を減らす。
- 選んだ型の「描き方」(`references/styles.md`) に合っているか。例: pictogram なのに質感を描き込んでいないか、realistic なのに平板になっていないか。
- 主要な形が角丸で欠けていないか。
- 暗い背景で輪郭が沈んでいないか。

## 5. 配布形式に変換する

```sh
~/.claude/skills/apple-icon/scripts/export.sh <出力先>
```

- `ios-1024.png` → `AppIcon.appiconset/` (Xcode 14 以降の単一サイズ形式。Assets.xcassets にそのまま入れられる)
- `macos-1024.png` → `AppIcon.icns` (16〜1024 の @1x/@2x を含む)

## 6. 報告する

選んだ型と、入力画像から何を残し何を捨てたかを 1〜2 文で述べ、生成ファイルを絶対パスで列挙する。
`sheet.png` を見て気になった点 (小サイズでの潰れなど) があれば、直さずに残したものとして書く。

## 制限

- Dark / Tinted / Clear のバリアントや Icon Composer の `.icon` 形式は作らない。求められたら、Dark は背景を暗くし前景を明るくした `artwork-dark.svg` を別に描いて同じ手順で書き出す。
- 角丸は超楕円 (n=5) による近似で、Apple の continuous corner と完全には一致しない。確認用であり、iOS の本番画像には角丸を掛けない。
- 描画にヘッドレス Chrome (`/Applications/Google Chrome.app`) と ImageMagick を使う。
