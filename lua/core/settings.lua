return {
  plugins = {
    completion = true,
    lsp = true,
    format = true,
    trouble = true,
    rainbow = true,
    neotest = true,
    embedded = true,
    dap = true,
    latex = true,
    obsidian = true,
    ai = true,
    bufferline = true,
    neoscroll = true,
    smear_cursor = true,
    persistence = true,
  },

  ui = {
    dashboard = "snacks", -- classic | snacks
    transparent = false,
  },

  experiments = {
    snacks = true,
  },

  sidebar = {
    width = 34,
    panels = {
      {
        id = "explorer",
        title = "Explorer",
        ft = "neo-tree",
        match = function(buf)
          return vim.b[buf].neo_tree_position == "left"
        end,
        open = function(ctx)
          require("neo-tree.command").execute({
            action = "show", source = "filesystem", position = "left", dir = ctx.root,
          })
        end,
        close = function()
          vim.cmd("Neotree close left")
        end,
      },
      {
        id = "latex_toc",
        title = "LaTeX TOC",
        ft = "tex-project-toc",
        height = 0.4,
        wo = { winbar = false },
        open = function(ctx)
          require("core.tex_toc").open(ctx)
        end,
      },
    },
    profiles = {
      default = { "explorer" },
      tex = { "explorer", "latex_toc" },
    },
    projects = {},
  },

  ime = {
    -- Squirrel (鼠须管) modal input-method bridge: English in Normal mode,
    -- per-buffer Chinese/English state restored in Insert mode. macOS only.
    squirrel_cli = true,
  },
}
