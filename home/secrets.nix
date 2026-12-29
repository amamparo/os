{ config, pkgs, ... }:
let
  key = "${config.xdg.configHome}/sops/age/keys.txt";
in
{
  # /usr/libexec/os/place-keys checks the key with it.
  home.packages = [ pkgs.age ];

  sops = {
    age.keyFile = key;
    defaultSopsFile = ../secrets/thinkpad.json;
    defaultSopsFormat = "json";
    secrets.alert_url = { };
  };

  # Without the key the unit would fail, and the switch with it. A skipped unit is a success, so /usr/libexec/os/report
  # looks for the secret itself.
  systemd.user.services.sops-nix.Unit.ConditionPathExists = key;
}
