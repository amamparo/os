{ config, lib, ... }:
let
  whenOnline = "/usr/libexec/os/online";
  # Signing out restarts the session's bus, and flatpak ends with it. It installs and updates without one as well.
  withoutBus = "DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent";
in
{
  services.flatpak = {
    enable = true;
    packages = [
      "com.brave.Browser"
      "com.mattjakeman.ExtensionManager"
      "com.valvesoftware.Steam"
      "fm.reaper.Reaper"
      "io.podman_desktop.PodmanDesktop"
      "org.gimp.GIMP"
      "org.rncbc.qpwgraph"
    ];
    # An app that the owner installs by hand stays. /usr/libexec/os/user-drift reports it, and nothing updates it.
    uninstallUnmanaged = false;
    # What an app may do is what the repo says. By default a permission that leaves the repo would stay in force.
    overrides = {
      writeMode = "replace";
      pruneUnmanagedOverrides = true;
    };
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
      Environment = withoutBus;
      # While one hangs, no other starts and nothing has failed.
      RuntimeMaxSec = "3h";
    };
  };
  systemd.user.timers.flatpak-managed-install = {
    Unit = {
      Description = "Install the declared apps that are missing";
      # As os-home.timer: it starts with the laptop, and anew with every sign-in after a sign-out.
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
    Environment = withoutBus;
    TimeoutStartSec = "3h";
    # Its age says how long the apps have not been updated. /usr/libexec/os/report reads it.
    ExecStartPost = "/usr/bin/touch ${config.xdg.stateHome}/os/apps-updated";
  };
}
