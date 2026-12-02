-- Formatting: Set up formatters using conform.nvim.

return {
    {
        "stevearc/conform.nvim",
        -- we need to add a tool to manage these formatters/tools.
        -- @see `mason-tools-installer`
        -- https://github.com/stevearc/conform.nvim/issues/104
        event = { "BufWritePre" },
        cmd = { "ConformInfo" },
        keys = {
            {
                -- Customize or remove this keymap to your liking
                "<leader>F",
                function()
                    require("conform").format({ async = true, lsp_fallback = false })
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
                    return { timeout_ms = 3000, lsp_fallback = false }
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
                terraform = { "terraform" },
                hcl = { "terraform" },
            },
            formatters = {
                sqlfluff = {
                    -- Prefer the active venv, then a project's own `sqlfluff-env/` venv (used by projects
                    -- that pin the sqlfluff version and rule plugins their CI uses), then sqlfluff on PATH.
                    command = function(_, ctx)
                        return require("config.utils.python").find_executable("sqlfluff", {
                            dirname = ctx.dirname,
                            project_venvs = { "sqlfluff-env" },
                        }) or "sqlfluff"
                    end,
                },
                terraform = {
                    command = "terraform",
                    args = { "fmt", "-" },
                    stdin = true,
                },
            },
        },
    },
}
