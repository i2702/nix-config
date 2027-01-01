{ pkgs, ... }:
let
  # 標準入力かファイルの中身(UTF-8)をクリップボードへ入れる。Mac と WSL で共通。
  clipboard = pkgs.writeShellApplication {
    name = "clipboard";
    text = ''
      if [[ $# -eq 0 && -t 0 ]]; then
        echo "使い方: clipboard <ファイル>... または <コマンド> | clipboard" >&2
        exit 1
      fi

      if [[ $(uname -s) == Darwin ]]; then
        # ssh 越しなどで LANG が無いと、pbcopy は入力を UTF-8 と見なさず文字化けする。
        cat -- "$@" | LC_CTYPE=UTF-8 /usr/bin/pbcopy
      else
        # Session 0 のクリップボードはデスクトップから見えないので、繋ぎ先を選び直す
        # (modules/zsh.nix の wsl-interop-gui)。
        # 見つからないまま進むと、見えない側へ入れたうえで成功を返してしまう。
        if ! sock=$(wsl-interop-gui); then
          echo "デスクトップに繋がる WSL interop がありません。Windows 側でタスク WSL-InteropAnchor が動いているか確認してください。" >&2
          exit 1
        fi
        export WSL_INTEROP="$sock"

        # Why not (clip.exe を使わない理由): 文字コードを中身から推測するため、UTF-16LE で
        # 渡しても「あ」のような短い日本語が化ける。BOM を付けると貼り付けた先頭に残り、
        # Shift-JIS にすると絵文字や é が失われる。
        #
        # 他のアプリがクリップボードを掴んでいると一時的に失敗するので、数回やり直す。
        # shellcheck disable=SC2016 # $text は PowerShell 側の変数
        if ! cat -- "$@" | /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe \
          -NoProfile -NonInteractive -Command '
            $text = [IO.StreamReader]::new([Console]::OpenStandardInput(), [Text.Encoding]::UTF8).ReadToEnd()
            foreach ($i in 1..5) {
              try { Set-Clipboard -Value $text -ErrorAction Stop; exit 0 }
              catch { Start-Sleep -Milliseconds 200 }
            }
            exit 1
          '; then
          echo "クリップボードへコピーできませんでした(入力が空の場合も失敗します)" >&2
          exit 1
        fi
      fi
    '';
  };
in
{
  home.packages = [ clipboard ];
}
