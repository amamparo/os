{ config, ... }:
{
  programs.git = {
    enable = true;
    signing = {
      format = "ssh";
      key = "${config.home.homeDirectory}/.ssh/id_ed25519.pub";
      signByDefault = true;
    };
    settings = {
      init.defaultBranch = "main";
      gpg.ssh.allowedSignersFile = "${config.xdg.configHome}/git/allowed_signers";
      merge.conflictStyle = "zdiff3";
    };
    # The owner's name and email address. This repo is public, so /usr/libexec/os/place-keys makes the file.
    includes = [ { path = "${config.xdg.configHome}/git/identity"; } ];
  };
  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options.navigate = true;
  };
}
