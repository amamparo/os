-- LazyVim loads this before its own options and before the extras, which read some of these as they load.
-- What is not set here is LazyVim's default.

-- The one with inlay hints and semantic highlighting. lua/plugins/lsp.lua makes it less strict.
vim.g.lazyvim_python_lsp = "basedpyright"

-- Without this, prettier also rewrites the files of projects that never chose it.
vim.g.lazyvim_prettier_needs_config = true

-- No plugin here needs them, and :checkhealth would warn about all four.
vim.g.loaded_python3_provider = 0
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0

-- For a Neovim that was not started from zsh. Last, so that a project's own tools still come first.
vim.env.PATH = vim.env.PATH .. ":" .. vim.env.HOME .. "/.local/share/mise/shims"
