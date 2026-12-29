{ config, ... }:
{
  # Not Home Manager's vimAlias, which would clash with the vim package. `\vim` starts that one.
  home.shellAliases = {
    docker = "podman";
    vi = "nvim";
    vim = "nvim";
  };
  home.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
  };
  home.sessionPath = [ "${config.home.homeDirectory}/.local/bin" ];

  programs.zsh = {
    enable = true;
    oh-my-zsh = {
      enable = true;
      theme = "robbyrussell";
      plugins = [ "git" ];
    };
  };
  programs.fzf.enable = true;
  programs.zoxide.enable = true;
  programs.mise = {
    enable = true;
    # `mise use --global` rewrites its config file, which it could not do to a link into the Nix store.
    mutableSettings = true;
  };
}
