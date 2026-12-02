local dashboard = require("core.settings").ui.dashboard == "snacks"

return {
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    opts = {
      bigfile = { enabled = true },
      dashboard = {
        enabled = dashboard,
        sections = {
          { section = "header" },
          { section = "keys", gap = 1, padding = 1 },
          { icon = " ", title = "Recent Files", section = "recent_files", indent = 2, padding = { 1, 1 } },
          { section = "startup" },
        },
      },
    },
    keys = dashboard and {
      { "<leader>h", function() Snacks.dashboard() end, desc = "Home / Dashboard" },
    } or {},
  },
}
