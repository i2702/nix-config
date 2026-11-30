{ pkgs, lib, ... }:
let
  # PowerToys は Windows 側のアプリケーションで、このLinux環境には本体をインストールしない。
  # Keyboard Manager のキー割り当て(default.json)だけを nix で管理する。
  # 内容が Windows 前提のため、Mac側では無効化する。
  #
  # activation で Windows のパスへ直接コピーする。home.file で symlink を張らないのは、
  # リンク先が nix store (Linux の絶対パス)で Windows 側から辿れないため。
  # PowerToys の GUI (Keyboard Manager エディタ)で変更した内容は switch で上書きされる。
  winHome = "/mnt/c/Users/m1205";
  kbmDir = "${winHome}/AppData/Local/Microsoft/PowerToys/Keyboard Manager";

  # 仮想キーコード。Keyboard Manager は "91;162;72" のように ';' 区切りで保存する。
  vk = {
    win = 91; # 左Win
    ctrl = 162; # 左Ctrl
    alt = 164; # 左Alt
    shift = 160; # 左Shift
    tab = 9;
    left = 37;
    up = 38;
    right = 39;
    down = 40;
    h = 72;
    j = 74;
    k = 75;
    l = 76;
    # 割り当て先をこの値にするとキー入力を握りつぶす(エディタの「Disable」)。
    disabled = 256;
  };

  keys = lib.concatMapStringsSep ";" toString;
  remap = from: to: {
    originalKeys = keys from;
    exactMatch = false;
    operationType = 0;
    newRemapKeys = keys to;
  };

  config = {
    remapKeys.inProcess = [ ];
    remapKeysToText.inProcess = [ ];
    remapShortcuts = {
      global = [
        # Windows 標準スナップ(Win+矢印)を vim 風の Win+Ctrl+HJKL で呼ぶ。
        (remap [ vk.win vk.ctrl vk.h ] [ vk.win vk.left ])
        (remap [ vk.win vk.ctrl vk.j ] [ vk.win vk.down ])
        (remap [ vk.win vk.ctrl vk.k ] [ vk.win vk.up ])
        (remap [ vk.win vk.ctrl vk.l ] [ vk.win vk.right ])

        # スナップは上の HJKL に一本化し、Win+矢印そのものは無効にする。
        # Keyboard Manager は自分が送出したキーを再処理しないので、
        # HJKL から送った Win+矢印はここで潰されない。
        (remap [ vk.win vk.left ] [ vk.disabled ])
        (remap [ vk.win vk.down ] [ vk.disabled ])
        (remap [ vk.win vk.up ] [ vk.disabled ])
        (remap [ vk.win vk.right ] [ vk.disabled ])

        # Win+Tab をタスクビューではなくウィンドウ切替(Alt+Tab)にする。
        (remap [ vk.win vk.tab ] [ vk.alt vk.tab ])
        (remap [ vk.win vk.shift vk.tab ] [ vk.alt vk.shift vk.tab ])
      ];
      appSpecific = [ ];
    };
    remapShortcutsToText = {
      global = [ ];
      appSpecific = [ ];
    };
  };

  configFile = pkgs.writeText "powertoys-kbm-default.json" (builtins.toJSON config);
in
{
  home.activation = lib.mkIf pkgs.stdenv.isLinux {
    powertoysKeyboardManager = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ -d "${kbmDir}" ]; then
        run install -m 644 ${configFile} "${kbmDir}/default.json"
        # 稼働中のエンジンはファイルを監視していない。エディタが保存時に送るのと同じ
        # 名前付きイベントを立てて再読込させる。PowerToys が止まっていればイベントが
        # 存在せず失敗するが、次回起動時にファイルから読まれるので無視してよい。
        run /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe -NoProfile -Command \
          "try { [System.Threading.EventWaitHandle]::OpenExisting('PowerToys_KeyboardManager_Event_Settings').Set() | Out-Null } catch {}" \
          || true
      fi
    '';
  };
}
