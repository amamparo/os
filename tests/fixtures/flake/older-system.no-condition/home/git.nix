{
  systemd.user.services.example = {
    Unit.OnFailure = [ "os-user-failed@%n.service" ];
    Unit.OnSuccess = [ "os-user-succeeded@%n.service" ];
    Service.ExecStart = "/usr/libexec/os/example";
  };
}
