{ lib, pkgs, ... }:
let
  # The newest releases, which the pipeline's daily run writes down (.github/workflows/publish.yml).
  pins = lib.importJSON ./herdr.json;
  package =
    name: installPhase:
    pkgs.stdenvNoCC.mkDerivation {
      pname = "herdr-${name}";
      inherit (pins.${name}) version;
      src = pkgs.fetchurl { inherit (pins.${name}) url sha256; };
      sourceRoot = ".";
      nativeBuildInputs = [ pkgs.makeWrapper ];
      inherit installPhase;
      # The maker's programs stay as they are and run on Fedora's own libraries. Tied to the libraries of nixpkgs,
      # the app could not load Fedora's graphics driver.
      dontFixup = true;
    };

  core = package "core" ''
    install -D herdr-core $out/bin/herdr-core
    ln -s herdr-core $out/bin/hc
  '';
  # The app reads both switches from its environment, before the settings file that it rewrites itself.
  app = package "app" ''
    install -D herdr-app/herdr-app $out/libexec/herdr-app
    install -D --mode 0644 herdr-app/herdr-app.svg --target-directory $out/share/icons/hicolor/scalable/apps
    makeWrapper $out/libexec/herdr-app $out/bin/herdr-app --set HERDR_TELEMETRY 0 --set HERDR_APP_NO_UPDATE 1
  '';
in
{
  home.packages = [
    app
    core
  ];
  # The owner wants terminals and agents to go on after a sign-out. herdr would switch this on by itself, unseen.
  home.activation.linger = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run /usr/bin/loginctl enable-linger
  '';
  xdg.desktopEntries.herdr-app = {
    name = "Herdr";
    comment = "Terminals and coding agents that keep running";
    exec = "${app}/bin/herdr-app";
    icon = "herdr-app";
    categories = [ "Development" ];
    settings.StartupWMClass = "herdr-app";
  };
}
