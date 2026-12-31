{ ... }:
{
  # Cloudflare CLI (cf) の認証情報を OS キーリングではなくファイルに置く。
  # 本体は pnpm のグローバルインストールで、nix では管理していない。
  #
  # hosts/linux.nix からのみ import する。Mac の Keychain はログイン時に開錠され、
  # 避ける理由がないため。
  #
  # initContent (.zshrc) に置かないのは、対話シェルでしか読まれず、スクリプトや
  # エージェントから呼んだ cf がキーリングの開錠待ちで止まるため。
  # home.sessionVariables に置かないのは、__HM_SESS_VARS_SOURCED を引き継いだ
  # 既存セッション (tmux 等) の新しいシェルに反映されないため。
  programs.zsh.envExtra = ''
    export CLOUDFLARE_AUTH_USE_KEYRING=false
  '';
}
