{
  config,
  lib,
  pkgs,
  ...
}:
let
  home = config.home.homeDirectory;
  sandbox = ".var/app/fm.reaper.Reaper/config";
  resources = "${sandbox}/REAPER";
  themeFile = "Reapertips Theme.ReaperThemeZip";

  # Reapertips Theme, made by Alejandro Hernandez from https://reapertips.com, CC BY-NC-SA 4.0,
  # https://creativecommons.org/licenses/by-nc-sa/4.0/. The files are as he published them, with his licence text.
  reapertips = ./files/reapertips;

  # His colours for menus and dialogs, changed here: larger text, menus, scrollbars and lists.
  sizes = {
    default_font_size = 14;
    menubar_height = 20;
    menubar_font_size = 14;
    scrollbar_width = 17;
    scrollbar_min_thumb_height = 20;
    combo_height = 24;
  };
  dialogs = lib.concatMapStringsSep "\n" (
    line:
    let
      name = lib.head (lib.splitString " " line);
    in
    if sizes ? ${name} then "${name} ${toString sizes.${name}}" else line
  ) (lib.splitString "\n" (lib.readFile (reapertips + "/libSwell-user.colortheme")));

  # The makers' own builds: the ones in nixpkgs need libraries from the Nix store, which the sandbox cannot see.
  sws = pkgs.fetchzip {
    # The maker moves a version to the second place when the next one is out.
    urls = map (place: "https://sws-extension.org/download/${place}/sws-2.14.0.7-Linux-x86_64.tar.xz") [
      "featured"
      "old"
    ];
    stripRoot = false;
    hash = "sha256-6C+WsgnyPZDjgCqvmbvbRuetd63kVW+8KVTEFBs5/8M=";
  };
  # It needs libxml2.so.2, which REAPER's Flatpak lost on 2026-11-07. REAPER starts without it, and loads it once
  # https://github.com/flathub/fm.reaper.Reaper/pull/124 or the like has arrived.
  reapack = pkgs.fetchurl {
    url = "https://github.com/cfillion/reapack/releases/download/v1.2.6/reaper_reapack-x86_64.so";
    hash = "sha256-NdgPY9gXTJZK9YnH2HxHKKoY8GiZ3Ohz4z+NVS0bx+A=";
  };

  fira = "${pkgs.fira-sans}/share/fonts/opentype";
  ini = lib.generators.toINI { };
in
{
  # /usr/libexec/os/reaper says what becomes of these. The owner's projects, licence and icons are not among them.
  systemd.user.services.reaper-settings = {
    Unit = {
      Description = "Put REAPER's files and settings in place, once REAPER is closed";
      # A system from before this script, which a rollback can bring back, must not raise an alarm at every sign-in.
      ConditionPathExists = "/usr/libexec/os/reaper";
      # The user manager outlives a sign-out (home/herdr.nix), and the next sign-in puts the settings back.
      PartOf = [ "graphical-session.target" ];
    };
    Service = {
      # Applying the user environment starts this, and must not wait until REAPER is closed.
      Type = "exec";
      # So that a changed environment starts it again.
      RemainAfterExit = true;
      ExecStart = "/usr/libexec/os/reaper ${
        pkgs.linkFarm "reaper-settings" {
          "home/Music/REAPER/Backups" = pkgs.emptyDirectory;
          "home/Music/REAPER/Peaks" = pkgs.emptyDirectory;
          # The theme's, in the two weights it uses. Its other font, Roboto, is in the image.
          "home/.local/share/fonts/FiraSans-Regular.otf" = "${fira}/FiraSans-Regular.otf";
          "home/.local/share/fonts/FiraSans-Bold.otf" = "${fira}/FiraSans-Bold.otf";
          "home/${sandbox}/pipewire/jack.conf.d/50-latency.conf" = pkgs.writeText "latency.conf" ''
            jack.properties = {
              node.latency = 128/48000
              node.lock-quantum = true
            }
          '';

          "home/${resources}/ColorThemes/${themeFile}" = "${reapertips}/${themeFile}";
          "home/${resources}/Data/ReapertipsTheme_ColorPalette.txt" =
            "${reapertips}/ReapertipsTheme_ColorPalette.txt";
          "home/${resources}/Data/reapertips-license.txt" = "${reapertips}/reapertips-license.txt";
          "home/${resources}/libSwell-user.colortheme" = pkgs.writeText "libSwell-user.colortheme" dialogs;
          "home/${resources}/Data/Grooves" = "${sws}/Data/Grooves";
          "home/${resources}/Scripts" = "${sws}/Scripts";
          "home/${resources}/UserPlugins/reaper_sws-x86_64.so" = "${sws}/UserPlugins/reaper_sws-x86_64.so";
          "home/${resources}/UserPlugins/reaper_reapack-x86_64.so" = reapack;

          # Many of these numbers are sums of switches, so a line here decides all the switches in it.
          "merge/reaper.ini" = pkgs.writeText "reaper.ini" (ini {
            REAPER = {
              lastthemefn5 = "${home}/${resources}/ColorThemes/${themeFile}";

              # Moving around: zoom at the cursor and at the track under the mouse, follow while playing.
              zoommode = 0;
              vzoommode = 3;
              viewadvance = 25;

              # Editing: start with a new project, items that extend and do not loop, no automatic fades.
              loadlastproj = 19;
              loopnewitems = 0;
              itemtimelock = 0;
              splitautoxfade = 40;
              hwfadex = 1;
              itemicons = 823807;
              midieditor = 198305;
              griddot = 0;
              projgridmin = 18;

              # Audio through PipeWire's JACK, which is what REAPER uses unless linux_audio_mode says otherwise.
              linux_audio_nch_in = 16;
              linux_audio_nch_out = 8;
              workbufmsex = 600;
              prebufperb = 50;

              # Recording and playback.
              recaddatloop = 23044;
              recfile_wildcards = "$track- $recpass00";
              promptendrec = 0;
              stopprojlen = 0;

              # A dated copy of the project every three minutes, and all peak files in one place.
              saveopts = 8;
              autosaveint = 3;
              autosavemode = 0;
              autosavedir = "${home}/Music/REAPER/Backups";
              altpeaks = 1;
              altpeakspath = "${home}/Music/REAPER/Peaks";

              # Smoother meters and waveforms.
              recupdatems = 33;
              vuupdfreq = 30;
              vudecay = 40;
            };
          });
          "merge/reaper-mouse.ini" = pkgs.writeText "reaper-mouse.ini" (ini {
            # Dragging the ruler scrolls and zooms. With Ctrl it edits the loop.
            MM_CTX_RULER = {
              mm_0 = "10 m";
              mm_2 = "1 m";
            };
            # The middle button drags the view.
            MM_CTX_ARRANGE_MMOUSE.mm_0 = "2 m";
            MM_CTX_MIDI_NOTE_CLK = {
              mm_0 = "1 m";
              mm_4 = "2 m";
            };
          });
          # The wheel scrolls; with Shift it scrolls sideways, with Ctrl it zooms, with Alt it changes track heights.
          # 216 is the sideways wheel, and 32060 is the MIDI editor.
          "merge/reaper-kb.ini" = pkgs.writeText "reaper-kb.ini" ''
            KEY 255 248 989 0
            KEY 255 252 988 0
            KEY 255 249 990 0
            KEY 255 250 972 0
            KEY 255 216 977 0
            KEY 255 248 40432 32060
            KEY 255 249 40431 32060
            KEY 255 216 40660 32060
          '';
        }
      }";
    };
    Install.WantedBy = [
      "default.target"
      "graphical-session.target"
    ];
  };
}
