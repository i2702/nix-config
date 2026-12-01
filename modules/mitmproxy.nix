{ pkgs, ... }:
{
  # Fire TV(Vega)の実機・VVD の Debug ビルドの通信を Mac で受けるプロキシ。
  # mitmproxy / mitmdump / mitmweb の 3 つが入る。起動の仕方と宛先の設定は
  # 各リポジトリのスクリプトが持つ(sptv-vega-tv-app の scripts/mitmproxy.sh)。
  #
  # Why not Charles: 有償で、試用のままだと 30 分ごとに終了する。設定も GUI と XML で、
  # 応答の書き換えをコードで持てない。mitmproxy はアドオン(Python)で書き換えを repo に置ける。
  #
  # ルート証明書は初回起動時に ~/.mitmproxy/ に作られる。nix では管理しない
  # (Mac ごとに違う秘密鍵を含むため)。
  home.packages = [ pkgs.mitmproxy ];
}
