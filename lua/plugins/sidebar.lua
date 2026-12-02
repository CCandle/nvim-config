return {
  "folke/edgy.nvim",
  lazy = false,
  init = function()
    vim.o.laststatus = 3
  end,
  config = function()
    local sidebar = require("core.sidebar")
    require("edgy").setup(sidebar.layout())
    sidebar.setup()
  end,
}
