{ pkgs, config, ... }:
{
  home.stateVersion = "24.11";

  # このリポジトリ自体への近道。実体は ghq 配下だがパスが長いので、
  # hms (home-manager switch) や cd から ~/nix-config で届くようにする。
  # mkOutOfStoreSymlink: nix store のコピーではなく作業ツリーを直接指すため、
  # 編集 → switch のループがそのまま回る。
  # パスをハードコードしないのは、ghq root がホストごとに違うため
  # (linux: ~/reporepo, mac: ~/Repository)。hosts/*.nix の設定から導出する。
  home.file."nix-config".source =
    let
      ghqRoot = builtins.replaceStrings [ "~" ] [ config.home.homeDirectory ]
        config.programs.git.settings.ghq.root;
    in
    config.lib.file.mkOutOfStoreSymlink "${ghqRoot}/github.com/i2702/nix-config";

  home.packages = with pkgs; [
    ripgrep
  ];

  imports = [
    ./modules/bat.nix
    ./modules/zsh.nix
    ./modules/git.nix
    ./modules/herdr-app.nix
    ./modules/tmux.nix
    ./modules/vim.nix
    ./modules/neovim.nix
    ./modules/gh.nix
    ./modules/ghq.nix
    ./modules/gwq.nix
    ./modules/fzf.nix
    ./modules/forgit.nix
    ./modules/lazygit.nix
    ./modules/mdp.nix
    ./modules/rust.nix
    ./modules/powertoys.nix
    ./modules/ghostty.nix
    ./modules/zed.nix
    ./modules/claude-code.nix
    ./modules/aobazuku.nix
    ./modules/owari.nix
    ./modules/clipboard.nix
  ];

  programs.home-manager.enable = true;
}
