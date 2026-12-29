# What /usr/libexec/os/user-drift compares the owner's account with.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  ini = lib.generators.toINI {
    mkKeyValue = key: value: "${key}=${toString (lib.hm.gvariant.mkValue value)}";
  } config.dconf.settings;
in
{
  xdg.dataFile."os/apps".text = lib.concatLines (
    map (app: app.appId) config.services.flatpak.packages
  );

  xdg.dataFile."os/overrides".text = lib.concatLines (
    lib.attrNames config.services.flatpak.overrides.settings
  );

  # Written by dconf itself, because it does not print a value the way Home Manager does.
  xdg.dataFile."os/settings".source =
    pkgs.runCommand "declared-settings"
      {
        inherit ini;
        passAsFile = [ "ini" ];
        nativeBuildInputs = [ pkgs.dconf ];
      }
      ''
        mkdir settings
        cp "$iniPath" settings/declared
        dconf compile database settings
        echo "file-db:$PWD/database" > profile
        DCONF_PROFILE=$PWD/profile dconf dump / > "$out"
        [ -s "$out" ]
      '';
}
