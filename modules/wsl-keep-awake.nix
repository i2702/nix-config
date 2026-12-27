{ pkgs, ... }:
let
  # WSL を操作している間だけ Windows の自動スリープを止める。
  #
  # SSH 越しの入力は Windows の入力として数えられず、放っておくと作業中でも
  # スリープする。最近の操作があれば Windows へスリープ抑止を要求し、4分持たせて
  # 手放す。操作が続いていれば、タイマーが次の回を起動して要求を出し直す。
  #
  # Why not (SSH が繋がっているかで判定しない理由): herdr は接続を張りっぱなしに
  # するので、離席中も繋がったままで永久にスリープしなくなる。
  #
  # Why not (端末の出力 = mtime で判定しない理由): herdr は放置中のペインにも
  # 定期的に書き込むことがある。入力 = atime なら人が触ったときだけ進む。
  #
  # Why not (抑止を出しっぱなしの常駐にしない理由): WSL 側だけが落ちたときに
  # Windows 側のプロセスが残ると、スリープしなくなる。期限つきなら必ず解ける。
  wsl-keep-awake = pkgs.writeShellApplication {
    name = "wsl-keep-awake";
    runtimeInputs = [
      pkgs.glibc.bin
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      window=300 # この秒数以内の操作を「操作中」とみなす
      hold=240   # 1回の抑止を持たせる秒数

      active_tty() {
        local tty now
        now=$(date +%s)
        for tty in /dev/pts/[0-9]*; do
          (( now - $(stat -c %X "$tty" 2>/dev/null || echo 0) < window )) && return 0
        done
        return 1
      }

      # 長い作業を Claude Code に任せて端末を触っていない間も、会話ログは進む。
      active_claude() {
        [[ -n $(find "$HOME/.claude/projects" -name '*.jsonl' \
          -newermt "-$window seconds" -print -quit 2>/dev/null) ]]
      }

      if active_tty; then
        reason="tty"
      elif active_claude; then
        reason="claude"
      else
        echo "idle"
        exit 0
      fi
      [[ ''${1:-} == --check ]] && { echo "active: $reason"; exit 0; }

      # ES_CONTINUOUS | ES_SYSTEM_REQUIRED。画面の消灯は止めない。
      # 0x80000001 と書くと PowerShell が負の Int32 と読み、uint に渡せない。
      ps1="\$ErrorActionPreference = 'Stop'
      \$ProgressPreference = 'SilentlyContinue'
      \$t = Add-Type -PassThru -Name Power -Namespace KeepAwake -MemberDefinition '[DllImport(\"kernel32.dll\")] public static extern uint SetThreadExecutionState(uint f);'
      if (\$t::SetThreadExecutionState(2147483649) -eq 0) { exit 1 }
      Start-Sleep $hold"
      encoded=$(printf '%s' "$ps1" | iconv -f UTF-8 -t UTF-16LE | base64 -w0)

      # systemd から起動すると WSL_INTEROP が無いので、使えるソケットを探す。
      # スリープ抑止はデスクトップが要らず、Session 0 のソケットでもよい。
      cd /mnt/c
      for sock in /run/WSL/*_interop; do
        [[ -S $sock ]] || continue
        echo "active: $reason (''${hold}s, $sock)"
        WSL_INTEROP=$sock /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe \
          -NoProfile -NonInteractive -EncodedCommand "$encoded" < /dev/null && exit 0
      done
      echo "Windows へスリープ抑止を要求できませんでした" >&2
      exit 1
    '';
  };
in
{
  # hosts/linux.nix からのみ import する。スリープまでの時間は Windows 側の設定なので
  # nix からは宣言できない(MANUAL.md「WSL の操作中は Windows をスリープさせない」)。
  home.packages = [ wsl-keep-awake ];

  systemd.user.services.wsl-keep-awake = {
    Unit.Description = "WSL の操作中は Windows のスリープを止める";
    Service = {
      Type = "oneshot";
      ExecStart = "${wsl-keep-awake}/bin/wsl-keep-awake";
    };
  };

  systemd.user.timers.wsl-keep-awake = {
    Unit.Description = "WSL の操作を30秒おきに調べる";
    Timer = {
      OnActiveSec = "10s";
      # 抑止中はサービスが動き続けるので、終わってから数える。
      OnUnitInactiveSec = "30s";
      AccuracySec = "5s";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
