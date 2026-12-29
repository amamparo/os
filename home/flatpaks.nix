{ config, lib, ... }:
let
  whenOnline = "/usr/libexec/os/online";
in
{
  services.flatpak = {
    enable = true;
    packages = [
      "com.brave.Browser"
      "com.mattjakeman.ExtensionManager"
      "com.valvesoftware.Steam"
      "io.podman_desktop.PodmanDesktop"
      "org.gimp.GIMP"
      "org.rncbc.qpwgraph"
    ];
    # An app that the owner installs by hand stays. Nothing updates or reports it yet.
    uninstallUnmanaged = false;
    # A unit that waits for its next try does not count as failed, so nobody would hear of it. The timers try again.
    restartOnFailure.enable = false;
    update.auto = {
      enable = true;
      onCalendar = "daily";
    };
  };

  systemd.user.services.flatpak-managed-install = {
    # Not at sign-in, but by the timer below.
    Install.WantedBy = lib.mkForce [ ];
    Service = {
      # Applying the user environment starts this, and must not wait for gigabytes of apps.
      Type = lib.mkForce "exec";
      ExecCondition = whenOnline;
    };
  };
  systemd.user.timers.flatpak-managed-install = {
    Unit = {
      Description = "Install the declared apps that are missing";
      # As os-home.timer: signing out ends an installation, and the next session goes on with it.
      PartOf = [ "graphical-session.target" ];
    };
    Timer = {
      OnActiveSec = "1min";
      OnCalendar = "hourly";
    };
    Install.WantedBy = [
      "timers.target"
      "graphical-session.target"
    ];
  };
  systemd.user.services.flatpak-managed-install-timer.Service = {
    ExecCondition = whenOnline;
    # Its age says how long the apps have not been updated. /usr/libexec/os/report reads it.
    ExecStartPost = "/usr/bin/touch ${config.xdg.stateHome}/os/apps-updated";
  };
}
