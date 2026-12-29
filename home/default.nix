{ config, lib, ... }:
{
  imports = [
    ./desktop.nix
    ./drift.nix
    ./flatpaks.nix
    ./git.nix
    ./herdr.nix
    ./ides.nix
    ./neovim.nix
    ./packages.nix
    ./reaper.nix
    ./secrets.nix
    ./shell.nix
  ];

  home.username = "aaron";
  home.homeDirectory = "/var/home/aaron";
  home.stateVersion = "26.11";

  # For /usr/libexec/os/home-rollback, which must work without a network.
  programs.home-manager.enable = true;

  targets.genericLinux.enable = true;
  # Its setup installs a system unit from the Nix store as root, which SELinux refuses to run.
  targets.genericLinux.gpu.enable = false;

  # The image's own units have theirs, which `just check` sees to.
  systemd.user.services =
    lib.genAttrs
      [
        "flatpak-managed-install"
        "flatpak-managed-install-timer"
        "nix-gc"
        "reaper-settings"
        "sops-nix"
        "vscode-extensions"
      ]
      (_: {
        Unit.OnFailure = [ "os-user-failed@%n.service" ];
        Unit.OnSuccess = [ "os-user-succeeded@%n.service" ];
      });
  assertions = lib.concatLists (
    lib.mapAttrsToList (name: service: [
      {
        assertion = service.Unit ? OnFailure && service.Unit ? OnSuccess;
        message = "silent-failure: ${name}.service has no OnFailure, or no OnSuccess that ends the alarm";
      }
      {
        assertion =
          !lib.hasPrefix "/usr/libexec/os/" (toString (service.Service.ExecStart or ""))
          || service.Unit ? ConditionPathExists;
        message = "older-system: ${name}.service fails on a system from before its script, and has no ConditionPathExists";
      }
    ]) config.systemd.user.services
  );

  # The IDEs and Podman Desktop talk to Podman through this. The unit is the host's own.
  xdg.configFile."systemd/user/sockets.target.wants/podman.socket".source =
    config.lib.file.mkOutOfStoreSymlink "/usr/lib/systemd/user/podman.socket";

  # How far back a rollback goes. Each environment adds a generation to two profiles, its own and the one that holds
  # the packages, and this expires both. Home Manager's own expiry leaves the packages.
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 90d";
  };
}
