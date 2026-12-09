-- Formatting: Set up formatters using conform.nvim.

return {
    {
        "stevearc/conform.nvim",
        event = { "BufWritePre" },
        cmd = { "ConformInfo" },
        keys = {
            {
                -- Customize or remove this keymap to your liking
                "<leader>F",
                function()
                    require("conform").format({ async = true })
                end,
                mode = "",
                desc = "Format buffer",
            },
        },
        opts = {
            notify_on_error = true,
            log_level = vim.log.levels.INFO,
            format_on_save = function(bufnr)
                local ft = vim.bo[bufnr].filetype
                if ft == "go" or ft == "terraform" or ft == "hcl" then
                    return { timeout_ms = 3000 }
                end
                return false
            end,
            formatters_by_ft = {
                sql = { "sqlfluff" },
                lua = { "stylua" },
                go = { "goimports", "gofumpt" },
                javascript = { "prettier" },
                javascriptreact = { "prettier" },
                typescript = { "prettier" },
                typescriptreact = { "prettier" },
                terraform = { "terraform_fmt" },
                hcl = { "terraform_fmt" },
            },
            formatters = {
                sqlfluff = {
                    -- Prefer sqlfluff from the active venv, then sqlfluff on PATH.
                    command = function()
                        return require("config.utils.python").find_executable("sqlfluff") or "sqlfluff"
                    end,
                },
            },
        },
    },
}
