---
name: herdr-open-file
description: >-
  作ったファイルをユーザーに見せる。Markdown は herdr の自動タイル分割(alt-s と同じ規則)の
  新しいペインに neovim で開き、画像は macOS の open で既定のアプリに開かせる。
  Markdown ファイルを新しく作ったときは、言われなくても常に使う。
  「開いて」「nvim で見せて」「ペインで開いて」と言われたときも使う。
---

# 作ったファイルを開いて見せる

```sh
python3 -I ~/.claude/skills/herdr-open-file/open.py <ファイル>          # 画像は open、それ以外は nvim
python3 -I ~/.claude/skills/herdr-open-file/open.py <ファイル> <エディタ>
```

- 画像(png・jpg・gif・webp・svg など)は、ペインを作らず `open` で Mac の既定のアプリに開かせる。
  出力は `{"opened_with": "open", "path"}`
- それ以外は、新しいペインにエディタ(既定は nvim)で開く。出力は `{"split": {"pane", "direction"}, "pane", "terminal"}`。
  `split` が null なら新しいタブに開いた

## いつ開くか

- Markdown ファイル(`.md`)を新しく作ったら、作り終えた時点で開く。中身を後から書き足すなら、書き終えてから 1 回だけ開く
- 既存の `.md` を書き換えただけのときは開かない(言われたら開く)
- 画像は、ユーザーに見せる目的で作ったときだけ開く。試験や撮影の途中で大量にできる画像は開かない
- `$HC_TERMINAL_ID` が空(herdr の外)なら、ペインには開かずパスだけ伝える(画像の open はしてよい)
- `hc run` で起動された子エージェントは開かない。開くのは親だけ
- 同じファイルを開いたペインがまだあれば、二重に開かない

## 仕組みと注意

- 分割先は `~/.config/herdr-app/mods/autotile/main.js` の規則を `open.py` で計算し直している。
  autotile の規則を変えたら `open.py` も揃える
  (mod.open では分割後のペインに起動するプログラムを渡せないため、`pane.split` の `argv` を使う)
- herdr-core が起動するプログラムの PATH には `~/.nix-profile/bin` が無いので、エディタは絶対パスに解決して渡す
- 4 分割済みで割れるペインが無いときは、新しいタブに開く
- 開いたペインは閉じない。片付けはユーザーに任せる
- フックにはしていない(2026-12-02 のユーザー判断)。開き忘れが目立つようならフック化を相談する
