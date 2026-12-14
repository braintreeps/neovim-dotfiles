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
                python = { "ruff_organize_imports", "ruff_format" },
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
                    -- Prefer sqlfluff from the active venv, then sqlfluff on PATH.
                    command = function()
                        return require("config.utils.python").find_executable("sqlfluff") or "sqlfluff"
                    end,
                },
                -- Prefer ruff from the active venv (projects pin its version), then Mason's ruff on PATH.
                ruff_format = {
                    command = function()
                        return require("config.utils.python").find_executable("ruff") or "ruff"
                    end,
                },
                ruff_organize_imports = {
                    command = function()
                        return require("config.utils.python").find_executable("ruff") or "ruff"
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
