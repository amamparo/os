{ pkgs, ... }:
{
  home.packages = with pkgs; [
    awscli2
    bat
    btop
    claude-code
    (clojure.override { jdk = jdk25_headless; })
    eza
    fd
    gh
    gitleaks
    herdr
    jdk25_headless
    jq
    just
    lazygit
    neovim
    podman-tui
    ripgrep
    uv
    vim
    yq-go
  ];
}
