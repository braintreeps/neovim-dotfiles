-- LSP: configure the Language Server Protocol (LSP) client.
local Utils = require("config.utils")
local LazyFileEvents = Utils.lazy.LazyFileEvents

return {
    {
        "j-hui/fidget.nvim",
        event = "VeryLazy",
        opts = {
            notification = {
                window = {
                    winblend = 0, -- transparent background
                },
            },
        },
    },
    {
        "neovim/nvim-lspconfig",
        event = LazyFileEvents,
        dependencies = {
            "mason.nvim",
            "j-hui/fidget.nvim",
            "saghen/blink.cmp",
            { "cosmicbuffalo/gem_install.nvim", opts = {} },
        },
        opts = {
            -- customize your keymap here, or disable a keymap by setting it to false
            keymap = {
                go_to_definition = "gd",
                go_to_declaration = "gD",
                go_to_references = "gr",
                go_to_implementation = "gi",
                jump_to_prev_diagnostic = "[d",
                jump_to_next_diagnostic = "]d",

                hover = "K",
                signature_help = "<C-k>",
                toggle_inlay_hints = "gh",

                diagnostic_explain = "<Leader>de",
                diagnostics_to_quickfix = "<leader>dq",
                toggle_diagnostics = "<Leader>dt",

                type_definition = "<Leader>cD",
                document_symbols = "<Leader>cs",
                lsp_rename = "<Leader>cr",
                lsp_code_action = "<Leader>ca",
                lsp_code_format = "<Leader>cf",
                lsp_info = "<Leader>ci",

                workspace_add_folder = "<Leader>cwa",
                workspace_remove_folder = "<Leader>cwr",
                workspace_list_folders = "<Leader>cwl",
                workspace_symbols = "<Leader>ws",
            },
            diagnostics = {
                severity_sort = true,
                float = { border = "rounded", source = "if_many" },
                underline = { severity = vim.diagnostic.severity.ERROR },
            },
            -- Contract between the two tables below:
            -- - `server_defs` keys are LSP server names (what `vim.lsp.enable` accepts).
            -- - `filetype_tooling[*].servers` entries and `gems` values MUST be keys in `server_defs`.
            -- - Mason package names live ONLY in `server_defs[name].mason`. They never appear in `filetype_tooling`.
            --
            -- `server_defs`: per-server config. The `mason` attribute overrides the Mason
            -- package name when it differs from the LSP server name (defaults to the key).
            server_defs = {
                lua_ls = {
                    mason = "lua-language-server",
                    settings = {
                        Lua = {
                            diagnostics = {
                                unusedLocalExclude = { "_*" }, -- Allow variables/arguments starting with '_' to be unused
                            },
                            workspace = {
                                checkThirdParty = false, -- Disable checking third-party libraries
                            },
                        },
                    },
                },
                gopls = {
                    -- mason = "gopls" (same as server name, so omitted)
                    cmd = { "gopls", "-remote=auto" },
                    settings = {
                        gopls = {
                            analyses = {
                                unusedparams = true,
                            },
                            staticcheck = true,
                            gofumpt = true,
                        },
                    },
                },
                -- Ruby LSP servers are not managed by mason
                ruby_lsp = {
                    mason = false,
                    -- nvim-lspconfig's version (in the pinned commit) compares cmd_cwd, which is unset on
                    -- a client that started with no other clients present, so the next Ruby buffer in the
                    -- project started a second ruby_lsp. Upstream now compares name and root_dir, as here;
                    -- drop this once lazy-lock.json pins a newer nvim-lspconfig.
                    reuse_client = function(client, config)
                        return client.name == config.name and client.root_dir == config.root_dir
                    end,
                    -- The rubocop server lints and formats. ruby-lsp's RuboCop add-on would
                    -- report every offense a second time and offer a second formatter.
                    init_options = { formatter = "none", linters = {} },
                },
                rubocop = { mason = false },
                -- Sorbet's server, from the project's bundle, only in projects set up for Sorbet.
                -- ruby-lsp leaves hover, definition and references in typed files to it.
                sorbet = {
                    mason = false,
                    filetypes = { "ruby" },
                    -- Runs in the project root, so `bundle exec` uses that project's Gemfile and
                    -- Sorbet reads its sorbet/config, wherever Neovim was opened
                    cmd = function(dispatchers, config)
                        return vim.lsp.rpc.start(
                            { "bundle", "exec", "srb", "tc", "--lsp" },
                            dispatchers,
                            { cwd = config.root_dir }
                        )
                    end,
                    root_dir = function(bufnr, on_dir)
                        -- vim.fs.root would return the sorbet/ directory, not the project
                        local file = vim.api.nvim_buf_get_name(bufnr)
                        local config = vim.fs.find("sorbet/config", { upward = true, path = vim.fs.dirname(file) })[1]
                        if config then
                            on_dir(vim.fs.dirname(vim.fs.dirname(config)))
                        end
                    end,
                },
                basedpyright = {},
                bashls = { mason = "bash-language-server" },
                terraformls = {
                    mason = "terraform-ls",
                    -- terraform-ls returns huge semanticTokens responses that
                    -- lock nvim's main thread applying highlights. Treesitter
                    -- handles syntax; disable semantic tokens for this server.
                    on_init = function(client)
                        client.server_capabilities.semanticTokensProvider = nil
                    end,
                },
                tflint = {
                    root_dir = function(bufnr, on_dir)
                        local root = vim.fs.root(bufnr, ".tflint.hcl")
                        if root then
                            on_dir(root)
                        end
                    end,
                },
                kotlin_lsp = {
                    mason = "kotlin-lsp",
                    cmd = function(dispatchers)
                        local java_home = Utils.lsp.java_home({ "21", "17" })
                        return vim.lsp.rpc.start(
                            { "intellij-server", "--stdio" },
                            dispatchers,
                            java_home and { env = { JAVA_HOME = java_home } } or nil
                        )
                    end,
                },
                yamlls = { mason = "yaml-language-server" },
                ts_ls = { mason = "typescript-language-server" },
            },
            -- Servers started outside `filetype_tooling`, by filetype. Their buffers get the same
            -- LSP keymaps (which explain when no server is attached) as filetype_tooling's. The
            -- plugin that starts each server adds its entry (see lua/plugins/java.lua).
            external_servers = {},
            -- `filetype_tooling`: per-filetype workflow tooling installed on demand
            -- when a buffer of that filetype is opened. Each entry can have:
            --   servers — LSP server names (must exist as keys in `server_defs`)
            --   tools   — Mason-managed formatters/linters
            --   gems    — gem_name -> LSP server name (server must exist in `server_defs`)
            filetype_tooling = {
                lua = {
                    servers = { "lua_ls" },
                    tools = { "stylua" },
                },
                go = {
                    servers = { "gopls" },
                    tools = { "goimports", "gofumpt" },
                },
                sh = {
                    servers = { "bashls" },
                    tools = { "shfmt" },
                },
                bash = {
                    servers = { "bashls" },
                    tools = { "shfmt" },
                },
                terraform = {
                    servers = { "terraformls", "tflint" },
                },
                kotlin = {
                    servers = { "kotlin_lsp" },
                },
                java = {
                    tools = { "jdtls" },
                },
                python = {
                    servers = { "basedpyright" },
                    tools = { "ruff" },
                },
                javascript = {
                    servers = { "ts_ls" },
                    tools = { "prettier" },
                },
                javascriptreact = {
                    servers = { "ts_ls" },
                    tools = { "prettier" },
                },
                typescript = {
                    servers = { "ts_ls" },
                    tools = { "prettier" },
                },
                typescriptreact = {
                    servers = { "ts_ls" },
                    tools = { "prettier" },
                },
                ruby = {
                    -- Ruby LSP servers are installed via gems, not mason
                    -- Map gem name to the LSP server it provides
                    gems = {
                        ["ruby-lsp"] = "ruby_lsp",
                        ["rubocop"] = "rubocop",
                    },
                },
                yaml = {
                    servers = { "yamlls" },
                },
            },
        },
        config = vim.schedule_wrap(function(_, opts)
            local blink = require("blink.cmp")
            local capabilities = vim.tbl_deep_extend(
                "force",
                {},
                vim.lsp.protocol.make_client_capabilities(),
                blink.get_lsp_capabilities(),
                opts.capabilities or {}
            )

            -- Pass opts to the keymap setup to be able to customize keymaps
            Utils.lsp.setup_keymaps(opts)
            Utils.lsp.setup_buffer_keymaps(opts)
            vim.diagnostic.config(vim.deepcopy(opts.diagnostics))

            -- Sorbet is enabled here rather than in filetype_tooling: its root_dir only starts it in
            -- projects with a sorbet/config, and keymaps shouldn't call it missing anywhere else
            if opts.server_defs.sorbet then
                vim.lsp.config(
                    "sorbet",
                    vim.tbl_deep_extend("force", { capabilities = capabilities }, opts.server_defs.sorbet)
                )
                vim.lsp.enable("sorbet")
            end

            -- Add FileType autocmd for lazy tooling installation
            local lsp_opts = {
                server_defs = opts.server_defs,
                filetype_tooling = opts.filetype_tooling,
                capabilities = capabilities,
            }
            vim.api.nvim_create_autocmd("FileType", {
                group = vim.api.nvim_create_augroup("lazy_lsp_tools", { clear = true }),
                callback = function(ev)
                    Utils.lsp.ensure_for_filetype(ev.match, lsp_opts)
                end,
            })

            -- Trigger for current buffer if it already has a filetype (e.g., opened from cmdline)
            local current_ft = vim.bo.filetype
            if current_ft and current_ft ~= "" then
                Utils.lsp.ensure_for_filetype(current_ft, lsp_opts)
            end
        end),
    },
    {
        "mason-org/mason.nvim",
        cmd = "Mason",
        dependencies = {
            {
                "cosmicbuffalo/mason-lock.nvim",
                opts = {
                    lockfile_scope = "locked_packages", -- only the packages below will be included in the lockfile
                    locked_packages = {
                        "stylua",
                        "shfmt",
                        "goimports",
                        "gofumpt",
                        "ruff",
                        "prettier",
                    },
                    silent = true,
                },
            },
        },
        keys = {
            { "<leader>cm", "<cmd>Mason<cr>", desc = "Mason" },
        },
        build = ":MasonUpdate",
        opts_extend = { "ensure_installed" },
        config = function(_, opts)
            require("mason").setup(opts)

            -- Patch mason's notify to use fidget instead of global vim.notify
            package.loaded["mason-core.notify"] = setmetatable({}, {
                __call = function(_, msg, level)
                    require("fidget.notification").notify(msg, level, {
                        group = "mason",
                        annote = "mason.nvim",
                    })
                end,
            })

            local mr = require("mason-registry")

            -- After a package installs, re-fire FileType so the new server or tool attaches. Fire it in
            -- every loaded buffer whose filetype requested that package, not just the current one:
            -- installs can take a while and the user may have switched buffers.
            mr:on("package:install:success", function(pkg)
                vim.defer_fn(function()
                    Utils.lsp.refire_filetype_for_package(pkg.name)
                end, 100)
            end)

            -- No eager mr.refresh() loop - all tools installed on-demand via Utils.lsp
        end,
    },
    {
        "folke/lazydev.nvim",
        ft = "lua",
        opts = {
            library = {
                { path = "${3rd}/luv/library", words = { "vim%.uv" } },
                { path = "snacks.nvim", words = { "Snacks" } },
                { path = "lazy.nvim", words = { "LazyVim" } },
            },
        },
    },
}
