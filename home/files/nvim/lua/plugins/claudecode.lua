return {
  {
    "coder/claudecode.nvim",
    -- From the start and not from its first key, so that a Claude Code in another terminal finds this editor.
    event = "VeryLazy",
    keys = {
      -- The same key as the extra's, for the file explorers there are here.
      { "<leader>as", false, ft = { "NvimTree", "neo-tree", "oil" } },
      {
        "<leader>as",
        "<cmd>ClaudeCodeTreeAdd<cr>",
        desc = "Add file",
        ft = { "NvimTree", "neo-tree", "oil", "minifiles", "netrw", "snacks_picker_list" },
      },
    },
  },
}
