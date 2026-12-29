{
  config,
  lib,
  pkgs,
  ...
}:
let
  vscode = "com.visualstudio.code";
  idea = "com.jetbrains.IntelliJ-IDEA-Ultimate";
  tools = "${config.home.profileDirectory}/bin";
  environment = {
    # The sandbox's own compilers and libraries fit each other, so its tools come first.
    PATH = "/app/bin:/usr/bin:${tools}";
    # Each app has a ~/.config of its own, where Git would find neither the owner's name nor the signing key.
    GIT_CONFIG_GLOBAL = "${config.xdg.configHome}/git/config";
  };
  # IntelliJ's terminal starts this on the host. IntelliJ also has $SHELL run a script that sets variables for a program it
  # starts in the sandbox, and that one (-c) stays there. Its name is not a shell's: IntelliJ would start one that it knows
  # with files of its own, which are not on the host.
  hostShell = pkgs.writeShellScriptBin "host-zsh" ''
    for argument; do
      case $argument in
        --*) ;;
        -*c*) exec ${tools}/zsh "$@" ;;
      esac
    done
    exec ${lib.getExe pkgs.host-spawn} ${tools}/zsh "$@"
  '';
in
{
  services.flatpak = {
    packages = [
      idea
      vscode
    ];
    overrides.settings = {
      # Flathub already lets this one see every file of the owner's and run any command on the host.
      ${vscode} = {
        Context.filesystems = [ "xdg-run/podman" ];
        Environment = environment;
      };
      # With org.freedesktop.Flatpak it can run any command on the host, which the owner allowed for its terminal.
      ${idea} = {
        Context.filesystems = [
          "/nix:ro"
          "xdg-run/podman"
        ];
        "Session Bus Policy"."org.freedesktop.Flatpak" = "talk";
        Environment = environment // {
          # Not its path in the Nix store: IntelliJ saves this in run configurations, and the store's changes.
          SHELL = "${tools}/host-zsh";
        };
      };
    };
  };

  home.packages = [ hostShell ];
  home.shellAliases = {
    code = "flatpak run ${vscode}";
    idea = "flatpak run ${idea}";
  };

  # Last, so that a settings file that cannot be read holds nothing else up.
  home.activation.vscodeSettings = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
    run /usr/libexec/os/merge-json ${
      (pkgs.formats.json { }).generate "vscode-settings.json" {
        "terminal.integrated.defaultProfile.linux" = "zsh";
        "terminal.integrated.profiles.linux".zsh = {
          path = "/app/bin/host-spawn";
          args = [ "${tools}/zsh" ];
        };
      }
    } "$HOME/.var/app/${vscode}/config/Code/User/settings.json"
  '';

  systemd.user.services.flatpak-managed-install.Unit.OnSuccess = [ "vscode-extensions.service" ];
  systemd.user.services.vscode-extensions = {
    Unit = {
      Description = "Install the declared VS Code extensions that are missing";
      # As in reaper.nix: a rollback can bring back a system from before this script.
      ConditionPathExists = "/usr/libexec/os/vscode-extensions";
    };
    Service = {
      Type = "exec";
      ExecCondition = "/usr/libexec/os/online";
      ExecStart = lib.escapeShellArgs [
        "/usr/libexec/os/vscode-extensions"
        "anthropic.claude-code"
      ];
      # An installation that hangs would otherwise go on for ever, and no later run would start or fail.
      RuntimeMaxSec = "30min";
    };
  };
}
