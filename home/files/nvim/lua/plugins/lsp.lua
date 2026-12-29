return {
  {
    "neovim/nvim-lspconfig",
    opts = {
      servers = {
        -- Its own default is far stricter, and noisy in projects that mypy already checks.
        basedpyright = { settings = { basedpyright = { analysis = { typeCheckingMode = "standard" } } } },
        -- The one LazyVim sets up is deprecated by its maker, and nixpkgs does not have the one that replaces it.
        kotlin_language_server = { enabled = false },
        just = {},
      },
    },
  },
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "just" } } },
  {
    "stevearc/conform.nvim",
    -- It would rewrite a whole document on saving, for one long line. As a linter it stays.
    opts = function(_, opts)
      for _, filetype in ipairs({ "markdown", "markdown.mdx" }) do
        opts.formatters_by_ft[filetype] = vim.tbl_filter(function(formatter)
          return formatter ~= "markdownlint-cli2"
        end, opts.formatters_by_ft[filetype] or {})
      end
    end,
  },
}
