{
  # Mac でしか使わないモジュール。共通の home.nix ではなくここから import する。
  imports = [
    ../modules/m1ddc.nix
    ../modules/mitmproxy.nix
    ../modules/raycast.nix
    ../modules/sleep.nix
  ];

  # Macの実際のログインユーザー名に合わせて調整すること(現時点では未確定のため
  # Linux側と同じ名前を仮置きしている)。
  home.username = "ayumi";
  home.homeDirectory = "/Users/ayumi";

  # ghq のクローン配置先。zsh 起動時の初期ディレクトリ(~/Repository)に合わせる。
  programs.git.settings.ghq.root = "~/Repository";
}
