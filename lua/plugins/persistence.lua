return {
    "folke/persistence.nvim",
    event = { "BufReadPre", "BufNewFile" },
    opts = {},
    init = function()
        vim.opt.sessionoptions = { "buffers", "curdir", "tabpages", "winsize" }
        local group = vim.api.nvim_create_augroup("RestoreSession", { clear = true })
        local stdin = false
        vim.api.nvim_create_autocmd("StdinReadPre", {
            group = group,
            callback = function() stdin = true end,
        })
        vim.api.nvim_create_autocmd("VimEnter", {
            group = group,
            once = true,
            callback = function()
                if vim.fn.argc() == 0 and not stdin then
                    require("persistence").load()
                end
            end,
        })
    end,
    keys = { -- 虽然是自动，但建议保留几个快捷键以防万一
    {
        "<leader>qs",
        function()
            require("persistence").load()
        end,
        desc = "Restore Session"
    }, {
        "<leader>ql",
        function()
            require("persistence").load({
                last = true
            })
        end,
        desc = "Restore Last Session"
    }, {
        "<leader>qd",
        function()
            require("persistence").stop()
        end,
        desc = "Don't Save Current Session"
    }}
}
