{ pkgs, lib, ... }:
let
  # WSL から Windows ネイティブの Zed を CLI 起動するためのコマンド。
  # bin/Zed.exe が CLI 本体で、--wsl <user@distro> を付けると WSL 内のパスを
  # Windows 側の Zed から開ける(GUI の wsl_connections と同じ仕組み)。
  # 注意: パスは絶対パスで渡すこと。Windows 側は WSL のカレントを知らないため、
  # 引数なし(カレント)や相対パスは解決できない。
  zedWinCli = "/mnt/c/Users/m1205/AppData/Local/Programs/Zed/bin/Zed.exe --wsl m1205062@Ubuntu";

  # 設定反映コマンド。カレントに依らず動くよう flake のパスを固定する。
  # -b backup は必須。管理対象パスに実体ファイルが居座っていると activation の
  # linkGeneration が中断し、ビルドは成功しているのに ~/.zshrc 等が古い世代を
  # 指したまま放置される(症状: 追加したはずの alias が効かない)。
  # -b があれば衝突ファイルを .backup へ退避して最後まで通る。
  hmSwitch =
    let
      target = if pkgs.stdenv.isDarwin then "mac" else "linux";
    in
    "home-manager switch -b backup --flake ~/nix-config#${target}";

  # デスクトップ(対話ユーザーの Windows セッション)に繋がる interop ソケットを1つ返す。
  #
  # Windows のサービスから起こされた WSL の interop は Session 0 に属する。Session 0 には
  # 対話デスクトップが無い(Session 0 Isolation)ため、そこへ頼んだ GUI の起動は画面に
  # 出ないどころか要求ごと握り潰される。しかも rundll32 は終了コード 0 を返すので、
  # 「成功したのにブラウザだけ開かない」という手掛かりの無い症状になる。
  #
  # どのソケットが Session 0 かは名前からも新しさからも判らない。実測では後からできた
  # 方(29248_interop)が Session 0 で、ディストロ起動時の 2_interop が Session 1 だった。
  # 実際に Windows のプロセスを1つ起こして SessionId を訊くしかない。これは 1 回 2-3 秒
  # かかるため、ソケットのパスと mtime をキーに結果をキャッシュする。ソケットは WSL の
  # VM が生きている限り作り直されないので、実質 Windows の再起動ごとに1回だけ払う。
  wslInteropGui = pkgs.writeShellApplication {
    name = "wsl-interop-gui";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
    ];
    text = ''
      cache_dir="''${XDG_CACHE_HOME:-$HOME/.cache}"
      cache="$cache_dir/wsl-interop-session"
      mkdir -p "$cache_dir"

      # 新しい順に見る。Session 0 を弾いた後はどれでも変わらないが、生きている見込みの
      # 高い方から当てる。-type s で symlink(1_interop)は落ち、その実体は候補に残る。
      while read -r sock; do
        name="''${sock##*/}"
        # 名前の pid が生きているものだけが有効。閉じた端末の残骸を掴まない。
        [ -d "/proc/''${name%%_*}" ] || continue

        key="$sock:$(stat -c %Y "$sock")"
        sid=""
        if [ -f "$cache" ]; then
          sid=$(awk -v k="$key" '$1 == k { print $2; exit }' "$cache")
        fi

        if [ -z "$sid" ]; then
          # shellcheck disable=SC2016 # $PID は PowerShell 側の変数
          # </dev/null は必須。付けないと powershell がこのループの標準入力
          # (= 候補一覧)を読み切ってしまい、2つ目以降の候補が試されない。
          sid=$(WSL_INTEROP="$sock" timeout 20 \
                  /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe \
                  -NoProfile -NonInteractive \
                  -Command '(Get-Process -Id $PID).SessionId' </dev/null 2>/dev/null \
                | tr -dc '0-9') || true
          # ソケットが残り connect も通るのに、それ経由の起動だけが "Invalid argument"
          # で落ちることがある。空を x として覚え、次からは飛ばす。
          [ -n "$sid" ] || sid=x
          printf '%s %s\n' "$key" "$sid" >> "$cache"
        fi

        case "$sid" in
          0 | x) continue ;;
          *)
            printf '%s\n' "$sock"
            exit 0
            ;;
        esac
      done < <(find /run/WSL -maxdepth 1 -name '*_interop' -type s -printf '%T@ %p\n' 2>/dev/null \
                 | sort -rn | cut -d' ' -f2-)

      exit 1
    '';
  };

  # $BROWSER の実体。WSL から Windows の既定ブラウザで URL を開く。
  wslOpenUrl = pkgs.writeShellApplication {
    name = "wsl-open-url";
    runtimeInputs = [ wslInteropGui ];
    text = ''
      url="''${1:?URL を指定してください}"

      # 呼び出し元のシェルが持つ WSL_INTEROP は当てにしない。SSH ログインには
      # WSL_INTEROP が渡らず、下の wsl-interop-refresh が候補の先頭を掴むだけなので、デスクトップの無い Session 0 のソケットが入っている。
      # 一般の interop(clip.exe など)はそれで困らないが、GUI はここで選び直さないと
      # 開かない。
      if sock=$(wsl-interop-gui); then
        export WSL_INTEROP="$sock"
      else
        printf '%s\n' "デスクトップに繋がる WSL interop がありません。Windows 側で WSL の端末を1つ開いてから再実行してください。" >&2
        exit 1
      fi

      # url.dll,FileProtocolHandler は URL を既定ハンドラ(= 既定ブラウザ)へ
      # 渡すための Windows の口。rundll32 はコマンドラインを cmd に通さず、
      # カンマ以降をそのまま 1 引数として扱うので、URL 中の & や % が
      # 壊れない(cmd.exe /c start だと & を ^& に自前で逃がす必要がある)。
      #
      # explorer.exe "$url" は使わない。URL を URL として解釈せず、既定の
      # フォルダ(ドキュメント)をエクスプローラーで開いてしまう。
      /mnt/c/Windows/System32/rundll32.exe url.dll,FileProtocolHandler "$url"
    '';
  };

  # open [URL|ファイル]。URL と html ファイルは Windows の既定アプリ、それ以外は従来どおり xdg-open。
  #
  # Ubuntu の /usr/bin/open (= xdg-open) に任せないのは、$DISPLAY があると
  # $BROWSER より先に xdg の既定ブラウザ(WSL 内の Linux 版 Chrome)を起動するため。
  # その Chrome が落ちても終了コードは 0 で、ブラウザだけ開かない症状になる。
  #
  # alias や zsh 関数にしないのは、スクリプトなど対話シェル以外からも効かせるため。
  wslOpen = pkgs.writeShellApplication {
    name = "open";
    runtimeInputs = [ wslOpenUrl ];
    text = ''
      case "''${1:-}" in
        [Hh][Tt][Tt][Pp]://* | [Hh][Tt][Tt][Pp][Ss]://*) exec wsl-open-url "$1" ;;
        *.[Hh][Tt][Mm] | *.[Hh][Tt][Mm][Ll])
          # 無いファイルは xdg-open に回し、そのエラー表示と終了コードを使う。
          if [ -f "$1" ]; then
            # file:// の URL に組み立てず Windows のパスで渡す。空白・日本語・# ・% を
            # 含む名前でも、エスケープ無しでそのまま開ける。
            win_path=$(wslpath -w "$1")
            exec wsl-open-url "$win_path"
          fi
          exec /usr/bin/xdg-open "$@"
          ;;
        # 名前だけで呼ぶと PATH 次第で自分に戻り得るので、絶対パスで呼ぶ。
        *) exec /usr/bin/xdg-open "$@" ;;
      esac
    '';
  };

  # ウィンドウタイトルの出し分け。Mac 専用。
  # ローカルで作業している間は " Mac"、Windows 機へ ssh している間は "󰖳 Win" に
  # 変えて、今どちらのマシンを触っているかをタイトルバーだけで判別できるようにする。
  # WSL 側は接続先の Windows 機そのもので出し分ける対象が無いため入れない。
  macOnly = lib.optionalString pkgs.stdenv.isDarwin ''
    # macOS のタイトルバーはターミナルのフォントではなくシステムフォントで描画され、
    # 持っていない字はインストール済みフォントへフォールバックする。そのため
    # 「ターミナルで見える字」と「タイトルバーで見える字」は一致しない。実機で確認した:
    #   U+F8FF  = Apple ロゴ。Apple のシステムフォント側が持つ (HackGen Console NF には無い)。
    #   U+F05B3 = Nerd Font の Windows ロゴ (nf-md-microsoft_windows)。HackGen が持ち、
    #             フォールバックで拾われた。同じ Nerd Font でも nf-fa-windows (U+F17A) や
    #             nf-seti-windows (U+E62A) は拾われず豆腐になったので、この字でなければ駄目。
    _window_title_local=$'\U0000F8FF Mac'

    _set_window_title() {
      printf '\033]2;%s\a' "$1"
    }

    # ssh 先ごとのタイトル。表に無いホストでは何も返さず、タイトルはローカルのまま据え置く。
    # 判定材料はコマンドラインの引数と、ssh -G が解決した設定 (hostname 等) の両方。
    #
    # Why not (引数の見た目だけで判定しない理由): ~/.ssh/config に Host エイリアスを
    # 書いて `ssh wsl` と打つようにした途端、コマンドラインから IP が消えて判定が外れ、
    # タイトルが "ssh wsl" のまま残った (Ghostty 側が実行中コマンドを出したもの)。
    # ssh -G は接続せずに設定を解決して出力するだけの副作用の無いオプションなので、
    # エイリアス経由でも解決後の hostname で拾える。エイリアス名そのものも見ているのは、
    # -G が失敗する呼び方 (引数不足など) をしたときの保険。
    _window_title_for_ssh() {
      local target="$* $(command ssh -G "$@" 2>/dev/null)"
      case "$target" in
        # WSL の入った Windows 機 (ssh wsl / ssh m1205062@192.168.1.254 -p 2222)。
        # ユーザ名やオプションの並び順に依存しないよう、ホストだけで判定する。
        *192.168.1.254*|(|*[[:space:]])wsl(|[[:space:]]*)) print -r -- $'\U000F05B3 Win' ;;
      esac
    }

    # ssh している間だけタイトルを差し替え、抜けたらローカルへ戻す。
    # Why not: ウィンドウタイトルは Ghostty ウィンドウ全体の属性で、マルチプレクサのペインごとには
    # 持てない。複数ペインで同時に ssh すると最後に出入りしたペインの状態が全体に出る。
    ssh() {
      local remote
      remote=$(_window_title_for_ssh "$@")
      [[ -n "$remote" ]] && _set_window_title "$remote"
      command ssh "$@"
      local ret=$?
      [[ -n "$remote" ]] && _set_window_title "$_window_title_local"
      return $ret
    }

    # Why not (無条件で呼ばない理由): .zshrc は「ユーザーが見ている新しいシェル」以外でも
    # 実行される。Claude Code の shell snapshot (tty 無しの interactive zsh) も
    # この行に到達し、ssh 中の "󰖳 Win" を " Mac" へ
    # 巻き戻してしまう。実端末に繋がったシェルだけが起動時タイトルを主張する。
    [[ -t 0 ]] && _set_window_title "$_window_title_local"
  '';

  # WSL(Windows側との連携)に依存する部分。Macでは無効化する。
  wslOnly = lib.optionalString pkgs.stdenv.isLinux ''
    # 🔍 Mermaidプレビュー: mmp foo.mermaid
    mmp() {
      local input="''${1:?ファイルを指定してください}"
      local out="''${input%.*}.png"
      mmdc -i "$input" -o "$out" -b transparent -w 1400 && explorer.exe "$(wslpath -w "$out")"
    }

    export PATH="/snap/bin:$PATH"

    # WSL の systemd=true では appendWindowsPath で足されるはずの Windows 側
    # ディレクトリがユーザーセッションに渡らない。explorer.exe / clip.exe /
    # shutdown.exe / powershell.exe が名前で引けなくなるため自前で足す。
    # 末尾に置いて Linux 側のコマンドを優先させる(find や sort が .exe に
    # 取られると壊れるため)。
    export PATH="$PATH:/mnt/c/Windows/System32:/mnt/c/Windows:/mnt/c/Windows/System32/WindowsPowerShell/v1.0"

    # WSL_INTEROP を生きているソケットに繋ぎ直す(上の PATH 問題と根本原因は同じ)。
    #
    # systemd=true ではユーザーのシェルが login 経由で起動し wsl.exe の子孫に
    # ならないため、WSL_INTEROP が渡ってこない。この変数が無いと /init は
    # ディストロ初回起動時の interop(/run/WSL/1_interop)にフォールバックする。
    #
    # 避けたいのは Session 0(サービス用の非対話セッション)のソケットを掴むこと。
    # Session 0 にはデスクトップが無く、実ディスプレイも見えない
    # (1024x768 の "WinDisc" 擬似ディスプレイのみ)。
    # 症状: ControlMyMonitor がモニタを1台も列挙できない
    # (modules/controlmymonitor.nix)。
    #
    # どのソケットが Session 0 かはソケット名からは判別できない。名前の新しさも
    # 当てにならず、実測ではむしろ逆だった: 1_interop の実体 2_interop が
    # Session 1(console にログイン中のユーザー)で、Windows のサービスから
    # 起動された wsl.exe が後から作った 29248_interop が Session 0 だった。
    # ここで 1_interop の実体を Session 0 と決めつけて除外していたため、唯一の
    # 正しい候補が捨てられていた。候補は絞らず全部返す。
    #
    # 1つに決め打たず列挙で返すのも同じ理由。ソケットはファイルとして存在し
    # zsocket の connect も通るのに、それ経由の Windows プロセス起動だけが
    # "Invalid argument" (exit 1) で落ちることもある。-S でも connect でも
    # 見分けられないので、実際に使って確かめ、駄目なら次の候補へ進む責務は
    # 呼び出し側に持たせる(modules/controlmymonitor.nix の cmm-ensure)。
    wsl-interop-list() {
      local sock pid
      # (=Nom): ソケットのみ / 無ければ空 / 新しい順。symlink(1_interop)は lstat で
      # 弾かれるが、その実体(2_interop 等)は候補に残る。
      for sock in /run/WSL/*_interop(=Nom); do
        # 名前の pid が生きているものだけが有効。閉じた端末の残骸を掴まない。
        pid="''${sock:t}"
        [[ -d "/proc/''${pid%%_*}" ]] || continue
        print -r -- "$sock"
      done
    }

    # 起動時の初期値を入れるだけの軽い版。ソケットは接続元の端末を閉じると
    # 消えるので、長く開いたシェルではここで入れた値がいずれ無効になる。
    #
    # ここは Session を見ない。判定には Windows のプロセス起動が要り 2-3 秒かかるので、
    # 全シェルの起動を待たせてまで払う価値が無いため。clip.exe や shutdown.exe のような
    # GUI を伴わない interop は Session 0 でも問題なく動く。デスクトップが要る用途
    # (ブラウザ = wsl-open-url、ControlMyMonitor)は各自で選び直す責務を持つ。
    wsl-interop-refresh() {
      [[ -S "$WSL_INTEROP" ]] && return 0
      local sock
      sock=$(wsl-interop-list | head -1)
      [[ -n "$sock" ]] || return 1
      export WSL_INTEROP="$sock"
    }
    wsl-interop-refresh

    # ブラウザ起動は Windows 側に投げる。
    #
    # webbrowser crate や xdg-open は「$BROWSER → xdg の既定ブラウザ設定 →
    # デスクトップ環境別(WSL なら cmd.exe /c start)」の順に試す。ところが
    # WSL 内に Linux 版 Chrome が入っていると 2 段目で拾われてしまう
    # (xdg-settings get default-web-browser → com.google.Chrome.desktop)。
    # SSH ログインには WSLg の $DISPLAY が渡らない
    # ので、その Chrome は "Missing X server or $DISPLAY" で即死する。
    # 呼び出し側は spawn が通った時点で成功と見なすため、エラーも出ずに
    # ブラウザだけ開かないという症状になる(aoao の o キー)。
    # 最優先で見られる $BROWSER を埋めて、xdg 段階に落ちる前に決着させる。
    export BROWSER="wsl-open-url %s"

    # Workaround to prevent Claude Code from repeatedly spawning powershell.exe.
    # ref: https://github.com/anthropics/claude-code/issues/14352
    export CLAUDE_CODE_SKIP_WINDOWS_PROFILE=1
    export USERPROFILE="/mnt/c/Users/m1205"

    # Nodeに証明書を追加
    export NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt
  '';
in
{
  home.packages = lib.optionals pkgs.stdenv.isLinux [
    pkgs.nkf
    wslInteropGui
    wslOpenUrl
    wslOpen
  ];

  programs.zsh = {
    enable = true;

    oh-my-zsh = {
      enable = true;
      theme = "half-life";
      plugins = [ "git" ];
    };

    autosuggestion.enable = true;

    shellAliases = {
      t = "tmux";
      p = "pnpm";
      c = "claude";
      v-max = "claude --model fable --effort xhigh";
      lg = "lazygit";
      v = "nvim";
      nv = "nvim";
      vim = "nvim";
      le = "less";
      gr = ''grep -rniE --color=auto --exclude-dir={node_modules,dist,build,.git} -C 2'';
      # noglob: rg 'foo.*bar' のようにクォート無しで正規表現を渡せるようにする
      # 色やページャの制御は rg-page / rgf-page 側で持つ
      rg = ''noglob rg-page'';
      rgf = ''noglob rgf-page'';
      hms = hmSwitch;
      clip = "clipboard";
    } // lib.optionalAttrs pkgs.stdenv.isLinux {
      e = "explorer.exe";
      # WSL から Windows 本体を落とす/再起動する。.exe を付けないと Linux 側の
      # /sbin/shutdown が当たるため必ず付ける。/t 60 は取り消し猶予で、
      # 誤って叩いても winabort で止められる。WSL のディストリも一緒に終了する。
      winoff = "shutdown.exe /s /t 60";
      winreboot = "shutdown.exe /r /t 60";
      winabort = "shutdown.exe /a";
      # WSL: Windows ネイティブの Zed で開く(za は既存ウィンドウに追加)
      z = zedWinCli;
      za = "${zedWinCli} -a";
    } // lib.optionalAttrs pkgs.stdenv.isDarwin {
      # macOSでは zed CLI がPATHにないため、Zed.app 同梱のCLIを直接使う
      # -n で常に新しいウィンドウで開く(既存ウィンドウに追加したいときは za を使う)
      z = "/Applications/Zed.app/Contents/MacOS/cli -n";
      za = "/Applications/Zed.app/Contents/MacOS/cli -a";
    };

    initContent = lib.mkOrder 1200 ''
      # tmux内でのターミナルクエリ抑制(デバイス属性の表示を防ぐ)
      if [[ -n "$TMUX" ]]; then
          unset TMUX_PANE_INIT
      fi

      # 🎨 half-lifeテーマのプロンプトをカスタマイズ
      # フォーマット: カレントディレクトリ [ブランチ名] ステータス記号 λ
      if [[ "$ZSH_THEME" == "half-life-custom" ]] || [[ "$ZSH_THEME" == "half-life" ]]; then
        FMT_BRANCH=" ''${turquoise}[%b]%u%c''${PR_RST}"
        zstyle ':vcs_info:*:prompt:*' formats "''${FMT_BRANCH}"

        function steeef_precmd {
          (( PR_GIT_UPDATE )) || return
          if [[ -n "$(git ls-files --other --exclude-standard 2>/dev/null)" ]]; then
            PR_GIT_UPDATE=1
            FMT_BRANCH="''${PR_RST} ''${turquoise}[%b]%u%c''${hotpink} ●''${PR_RST}"
          else
            FMT_BRANCH="''${PR_RST} ''${turquoise}[%b]%u%c''${PR_RST}"
          fi
          zstyle ':vcs_info:*:prompt:*' formats "''${FMT_BRANCH}"
          vcs_info 'prompt'
          PR_GIT_UPDATE=
        }

        PROMPT="''${limegreen}%~%{$reset_color%}\$vcs_info_msg_0_''${orange} λ%{$reset_color%} "
      fi

      # Preferred editor
      export EDITOR='nvim'
      export VISUAL='nvim'

      unalias less 2>/dev/null
      less() {
        if [[ $# -eq 0 ]]; then
          bat --language=help --paging=always
        else
          bat "$@"
        fi
      }

      # 端末に出すときだけページャを挟む。bat --paging=auto は less に
      # --quit-if-one-screen を渡すので、1画面に収まる分はそのまま画面に残り、
      # 溢れたときだけ less が開く。パイプ・リダイレクト時は素通しする。
      #
      # --style=plain で bat の枠と行番号を落とす。rg 側が既に行番号やパスを
      # 出しており、bat の装飾が二重に付くと読みにくいため。
      page-if-long() {
        if [[ -t 1 ]]; then
          bat --language=help --paging=auto --style=plain
        else
          cat
        fi
      }

      # rg: ファイルの中身を検索する (rg エイリアスの実体)。
      # --pretty は色・見出し・行番号を固定する。パイプ先へ色を残すため、
      # 出力先が端末でなくても外さない (rg foo | le で色が消えないようにする)。
      #
      # command を付けないと、関数定義がパースされる時点で alias rg が展開されて
      # 自分自身を呼ぶ形になる。
      rg-page() {
        command rg --pretty "$@" | page-if-long
        # ページャ側ではなく rg の終了ステータスを返す (ヒット0 = 1)
        return $pipestatus[1]
      }

      # rgf: ファイル名(リポジトリ相対パス)を検索する (rgf エイリアスの実体)。
      # rg --files が出すパス一覧をもう一段 rg に通すだけなので、パターンは rg と
      # 同じ正規表現で書ける。旧実装の `--iglob` と違い `rgf '*.nix'` のように
      # 前後へ `*` を付ける必要がなく、`rgf nix` で中間一致する。-i や -v などの
      # オプションもそのまま効く。
      #
      # --smart-case は旧実装の --iglob (大文字小文字を無視するグロブ) の
      # 使い勝手に合わせたもの。小文字だけのパターンなら大小を区別しない。
      #
      # パスで絞りたい場合は引数ではなくパターンに書く (rgf 'modules/.*nix')。
      # 2つめの引数はパス指定として後段の rg に渡ってしまい、ファイル名検索では
      # なく中身の検索になる。
      rgf-page() {
        command rg --files \
          | command rg --color=always --no-heading --no-line-number --smart-case "$@" \
          | page-if-long
        return $pipestatus[2]
      }

      # ghq 管理下のリポジトリを fzf で選んで移動する。
      # alias の `cd $(ghq list -p | fzf)` にしないのは、fzf をキャンセルすると
      # コマンド置換が空になり、引数なしの cd = ホーム移動になってしまうため。
      # 引数は fzf の初期クエリになる (cg sptv → sptv で絞り込んだ状態で開く)。
      # --select-1: 候補が1つに絞れたら fzf を開かず即移動する (gwq cd と同じ挙動)。
      # --exit-0 は付けない。無言で終わるより、0件のまま fzf が開いて
      # クエリを打ち直せるほうが分かりやすいため。
      cg() {
        local dir
        dir="$(ghq list -p | fzf --query="$*" --select-1)" || return
        [[ -n "$dir" ]] && cd "$dir"
      }

      # 空Enterでls実行
      my-accept-line() {
        if [[ -z "$BUFFER" ]]; then
          BUFFER="ls"
        fi
        zle .accept-line
      }
      zle -N accept-line my-accept-line

      ${wslOnly}

      # nixのパスも無条件でprependする。/etc/zshrc等の標準フックに任せないのは、
      # ガード変数(__ETC_PROFILE_NIX_SOURCED)が環境系譜で一度しか効かず、
      # マルチプレクサ配下のネストしたログインシェルではpath_helperの並べ替えで
      # /usr/binが先頭に戻り、Apple git等がnix供給版より優先されてしまうため。
      export PATH="$HOME/bin:$HOME/.local/bin:$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:$PATH"
      typeset -U path PATH

      # bun completions
      [ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

      # bun
      export BUN_INSTALL="$HOME/.bun"
      export PATH="$BUN_INSTALL/bin:$PATH"

      # cargo install したバイナリ (zellij 等)。ツールチェーン本体は nix が
      # 供給する (modules/rust.nix)。先頭に足さないのは、WSL に rustup の
      # shim (~/.cargo/bin/cargo 等) が残っており、prepend すると nix 供給版
      # より優先されてしまうため。末尾なら cargo install 分だけが有効になる。
      export PATH="$PATH:$HOME/.cargo/bin"

      # vp node
      [ -f "$HOME/.vite-plus/env" ] && . "$HOME/.vite-plus/env"

      # pnpm add -g したパッケージのコマンド (cf 等)。`pnpm setup` に任せないのは、
      # .zshrc が nix store への symlink で書き込めず、書けても hms で消えるため。
      # PNPM_HOME を明示するのは、未設定だと macOS では ~/Library/pnpm になり
      # OS ごとに置き場所が分かれるため。末尾に足すのは、グローバルに入れた
      # パッケージが nix 供給のコマンドより優先されないようにするため。
      export PNPM_HOME="$HOME/.local/share/pnpm"
      export PATH="$PATH:$PNPM_HOME/bin"

      # 新規ターミナル(ホーム直起動)時の初期作業ディレクトリを ~/Repository に変更
      # マルチプレクサ自動起動より前に実行し、tmux セッションの初期ディレクトリにも反映させる。
      # $PWD == $HOME に限定することで、プロジェクト内で開いた新規ペインが飛ばされるのを防ぐ。
      if [[ "$PWD" == "$HOME" && -d "$HOME/Repository" ]]; then
        cd "$HOME/Repository"
      fi

      ${macOnly}

      # ==========================================
      # ターミナルマルチプレクサの自動起動
      #   - Zed のターミナル($ZED_TERM が設定される)     → tmux
      #   - それ以外(Ghostty など通常ターミナル)          → 何もしない
      #
      # 【同時起動の防止】既に tmux($TMUX)のセッション内にいる場合は何もしない。
      #   これで tmux 内で再帰的に tmux が起動するのを防ぐ($TMUX は子シェルへ継承される)。
      #
      # 【対話シェル限定】-o interactive のときだけ起動する。Zed エージェントパネルが
      #   実行するコマンドは非対話シェル(.zshrc を読み込まない)なので、そもそもここへ
      #   到達しないが、明示条件を付けて安全側に倒す。エージェントパネルの「ターミナル
      #   スレッド」のような対話ターミナルでは $ZED_TERM が立つため tmux が起動する。
      #   (補足: Zed には通常ターミナルとエージェント用ターミナルを区別する環境変数が
      #    無いため、Zed のターミナルは一律 tmux とする。)
      # ==========================================
      if [[ -o interactive && -n "$ZED_TERM" && -z "$TMUX" ]]; then
        command -v tmux &> /dev/null && tmux
      fi

      # マージ済みローカルブランチを削除
      git-prune-localbranch() {
        local target="''${1:?⚠️ 比較対象ブランチ名を指定してください}"
        if ! git rev-parse --verify "$target" &>/dev/null; then
          echo "⚠️ ブランチ '$target' は存在しません" >&2
          return 1
        fi
        git branch --merged "$target" | grep -v -E "^\*|^\s*(''${target}|master|develop)\$" | xargs -r git branch -d
      }

      # ローカル固有設定の読み込み(このマシン専用: ~/.zshrc.local)
      [[ -f ~/.zshrc.local ]] && source ~/.zshrc.local
    '';
  };
}
