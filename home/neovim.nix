{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs) vimPlugins;

  # By the names lazy.nvim gives them, which nixpkgs keeps, but for one.
  plugins =
    map (plugin: lib.nameValuePair plugin.pname plugin) (
      with vimPlugins;
      [
        LazyVim
        SchemaStore-nvim
        blink-cmp
        bufferline-nvim
        claudecode-nvim
        conform-nvim
        crates-nvim
        flash-nvim
        friendly-snippets
        gitsigns-nvim
        grug-far-nvim
        lazy-nvim
        lazydev-nvim
        lualine-nvim
        markdown-preview-nvim
        mini-ai
        mini-icons
        mini-pairs
        noice-nvim
        nui-nvim
        nvim-lint
        nvim-lspconfig
        nvim-treesitter
        nvim-treesitter-textobjects
        nvim-ts-autotag
        persistence-nvim
        plenary-nvim
        render-markdown-nvim
        rustaceanvim
        snacks-nvim
        todo-comments-nvim
        tokyonight-nvim
        trouble-nvim
        ts-comments-nvim
        venv-selector-nvim
        vim-moonfly-colors
        which-key-nvim
      ]
    )
    ++ [ (lib.nameValuePair "catppuccin" vimPlugins.catppuccin-nvim) ];
in
{
  programs.neovim = {
    enable = true;
    # The file it would write stands inside the directory below.
    sideloadInitLua = true;
    # On Neovim's own PATH, and after everything else on it, so that a project's own version of a tool comes first.
    extraPackages = with pkgs; [
      basedpyright
      bash-language-server
      biome
      docker-compose-language-service
      dockerfile-language-server
      go
      gofumpt
      golangci-lint
      gopls
      gotools
      hadolint
      inotify-tools
      just-lsp
      # Its own choice is a second JDK, for this one tool.
      (ktlint.override { jre_headless = jdk25_headless; })
      lua-language-server
      markdownlint-cli2
      markdown-toc
      marksman
      prettier
      ruff
      rust-analyzer-unwrapped
      shellcheck
      shfmt
      stylua
      taplo
      vscode-langservers-extracted
      vtsls
      yaml-language-server
    ];
  };

  # The icons that the plugins draw. The terminal takes them from this font when its own has none.
  home.packages = [ pkgs.nerd-fonts.symbols-only ];
  fonts.fontconfig.enable = true;

  xdg.configFile."nvim" = {
    source = ./files/nvim;
    # Neovim tells a file from its older version by size and date, and every file in the Nix store has the same date.
    onChange = "rm -rf ${config.xdg.cacheHome}/nvim/luac";
  };
  xdg.dataFile."nvim/store".source = pkgs.linkFarm "nvim-store" {
    plugins = pkgs.linkFarm "nvim-plugins" (lib.listToAttrs plugins);
    treesitter = pkgs.symlinkJoin {
      name = "nvim-treesitter-parsers";
      paths = vimPlugins.nvim-treesitter.withAllGrammars.dependencies;
    };
  };
}
