{
  imports = [
    ../modules/cf.nix
    ../modules/controlmymonitor.nix
    ../modules/wsl-keep-awake.nix
  ];

  home.username = "m1205062";
  home.homeDirectory = "/home/m1205062";

  # ghq のクローン配置先。例: ghq get d-kuro/gwq → ~/reporepo/github.com/d-kuro/gwq
  programs.git.settings.ghq.root = "~/reporepo";
}
