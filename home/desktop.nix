{ config, lib, ... }:
let
  inherit (lib.hm.gvariant) mkEmptyArray type;
  wallpaper = "file://${config.xdg.dataHome}/backgrounds/amber-d.jxl";
  terminalProfile = "2f0c1b8e6d5a4c7f9b3e8a1d0c6f5e24";
  spareProfile = "8c4d2a6f1e9b4b03a7d5c2f0e8b16a39";
in
{
  # Fedora's file of this name is a newer picture. This one is from gnome-backgrounds 50.0,
  # Copyright (c) 2023 David Lapshin, CC BY-SA 3.0, https://creativecommons.org/licenses/by-sa/3.0/
  xdg.dataFile."backgrounds/amber-d.jxl".source = ./files/amber-d.jxl;

  # GNOME Settings writes a choice of its own to ~/.config/mimeapps.list, which comes before this file.
  xdg.dataFile."applications/mimeapps.list".text = lib.generators.toINI { } {
    "Default Applications" = lib.genAttrs [
      "text/html"
      "x-scheme-handler/about"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
      "x-scheme-handler/mailto"
      "x-scheme-handler/unknown"
    ] (_: "com.brave.Browser.desktop");
  };

  dconf.settings = {
    "org/gnome/desktop/background" = {
      picture-options = "zoom";
      picture-uri = wallpaper;
      picture-uri-dark = wallpaper;
    };
    "org/gnome/desktop/screensaver".picture-uri = wallpaper;
    "org/gnome/desktop/interface" = {
      color-scheme = "prefer-dark";
      show-battery-percentage = true;
    };
    "org/gnome/desktop/peripherals/touchpad".speed = 0.19;
    "org/gnome/desktop/wm/preferences".button-layout = "appmenu:minimize,maximize,close";

    # The last four make room for the window-snapping extension's Super+Alt+arrows.
    "org/gnome/desktop/wm/keybindings" = {
      toggle-maximized = [
        "<Super><Alt>f"
        "<Alt>F10"
      ];
      switch-to-workspace-left = [ "<Super><Alt>Page_Up" ];
      switch-to-workspace-right = [ "<Super><Alt>Page_Down" ];
    };
    "org/gnome/shell/keybindings" = {
      shift-overview-up = mkEmptyArray type.string;
      shift-overview-down = mkEmptyArray type.string;
    };

    "org/gnome/shell" = {
      favorite-apps = mkEmptyArray type.string;
      # The image has the extensions, in the versions its GNOME needs. The first is Fedora's own default.
      enabled-extensions = [
        "background-logo@fedorahosted.org"
        "appindicatorsupport@rgcjonas.gmail.com"
        "blur-my-shell@aunetx"
        "no-overview@fthx"
        "rectangle@amamparo"
      ];
    };
    "org/gnome/shell/extensions/blur-my-shell/overview".blur = true;
    "org/gnome/shell/extensions/blur-my-shell/panel".blur = false;
    "org/gnome/shell/extensions/blur-my-shell/popup".blur = false;

    # The login shell stays the host's bash, so that a broken user environment never stands in the way of signing in.
    "org/gnome/Ptyxis" = {
      default-profile-uuid = terminalProfile;
      profile-uuids = [
        terminalProfile
        spareProfile
      ];
    };
    # For when the user environment, and zsh with it, is broken.
    "org/gnome/Ptyxis/Profiles/${spareProfile}".label = "bash";
    "org/gnome/Ptyxis/Profiles/${terminalProfile}" = {
      label = "zsh";
      palette = "Moonfly";
      use-custom-command = true;
      custom-command = "${config.home.profileDirectory}/bin/zsh";
    };

    # Flatpaks have one updater, which is the timer in flatpaks.nix.
    "org/gnome/software".download-updates = false;
  };
}
