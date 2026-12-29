-- home/neovim.nix puts the plugins and the parsers here, from the same nixpkgs as Neovim itself. The path in the Nix
-- store is used and not the link to it, because Neovim's cache of compiled Lua tells files apart by path, size and
-- date, and every file in the store has the same date.
local store = assert(vim.uv.fs_realpath(vim.fn.stdpath("data") .. "/store"))

vim.opt.rtp:prepend(store .. "/plugins/lazy.nvim")

-- This directory is read-only, so the files that LazyVim and lazy.nvim write for themselves go elsewhere. LazyVim
-- settles where before it reads options.lua.
local state = vim.fn.stdpath("state")
vim.g.lazyvim_json = state .. "/lazyvim.json"

require("lazy").setup({
  spec = {
    { "LazyVim/LazyVim", import = "lazyvim.plugins" },
    -- The extras stand here and not in lua/plugins, because LazyVim wants them between its own plugins and those.
    -- In the order :LazyExtras would give them: typescript, prettier, then the rest by name.
    { import = "lazyvim.plugins.extras.lang.typescript" },
    { import = "lazyvim.plugins.extras.formatting.prettier" },
    { import = "lazyvim.plugins.extras.ai.claudecode" },
    { import = "lazyvim.plugins.extras.lang.docker" },
    { import = "lazyvim.plugins.extras.lang.git" },
    { import = "lazyvim.plugins.extras.lang.go" },
    { import = "lazyvim.plugins.extras.lang.json" },
    { import = "lazyvim.plugins.extras.lang.kotlin" },
    { import = "lazyvim.plugins.extras.lang.markdown" },
    { import = "lazyvim.plugins.extras.lang.python" },
    { import = "lazyvim.plugins.extras.lang.rust" },
    { import = "lazyvim.plugins.extras.lang.toml" },
    { import = "lazyvim.plugins.extras.lang.typescript.biome" },
    { import = "lazyvim.plugins.extras.lang.yaml" },
    { import = "lazyvim.plugins.extras.linting.eslint" },
    { import = "lazyvim.plugins.extras.util.dot" },
    { import = "plugins" },
    { "nvim-treesitter/nvim-treesitter", opts = { install_dir = store .. "/treesitter" } },
    -- The tools come from nixpkgs too. Without this, Mason would download them.
    { "mason-org/mason.nvim", enabled = false },
    { "mason-org/mason-lspconfig.nvim", enabled = false },
  },
  defaults = { lazy = false, version = false },
  -- Every plugin comes from the store. One that is missing there is an error and is never cloned.
  dev = { path = store .. "/plugins", patterns = { "" }, fallback = false },
  install = { missing = false, colorscheme = { "moonfly", "habamax" } },
  pkg = { enabled = false },
  rocks = { enabled = false },
  checker = { enabled = false },
  change_detection = { enabled = false },
  lockfile = state .. "/lazy-lock.json",
  performance = {
    rtp = {
      disabled_plugins = {
        "gzip",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
