local Utils = require("config.utils")

local M = {}

-- Tracks what filetypes we've completed on-demand LSP setup for
local processed_filetypes = {}

---@param gems table<string, string> gem_name -> lsp_server_name
---@param lsp_opts table
local function install_gems(gems, lsp_opts)
    local gem_install = require("gem_install")

    local configure_gem_server = function(server)
        local server_config = lsp_opts.server_defs[server] or {}
        if lsp_opts.capabilities then
            server_config = vim.tbl_deep_extend("force", { capabilities = lsp_opts.capabilities }, server_config)
        end
        vim.lsp.config(server, server_config)
        pcall(vim.lsp.enable, server)
    end

    for gem_name, server in pairs(gems) do
        -- Check if the executable is already available before trying gem install
        if vim.fn.executable(gem_name) == 1 then
            -- Server is already available, so configure and enable it
            configure_gem_server(server)
        else
            -- Need to install the gem first
            gem_install.install(gem_name, function(installed, _, err)
                if installed then
                    configure_gem_server(server)
                end
            end)
        end
    end
end

function M.ensure_for_filetype(ft, lsp_opts)
    if processed_filetypes[ft] then
        return
    end
    processed_filetypes[ft] = true

    local config = lsp_opts.filetype_tooling[ft]
    if not config then
        return
    end

    vim.defer_fn(function()
        -- Install mason tools
        if config.tools and #config.tools > 0 then
            Utils.mason.install_tools(config.tools)
        end

        -- Install mason LSP servers
        if config.servers then
            Utils.mason.install_servers(config.servers, lsp_opts, ft)
        end

        -- Install gems via gem_install.nvim (gems is a map of gem_name -> lsp_server)
        if config.gems then
            install_gems(config.gems, lsp_opts)
        end
    end, 100)
end

local java_homes = {}

--- Returns the home of the first mise-managed JDK among `versions`, or nil when mise has none.
---@param versions string[]
---@return string?
function M.java_home(versions)
    for _, version in ipairs(versions) do
        if java_homes[version] == nil then
            local ok, result = pcall(function()
                return vim.system({ "mise", "where", "java@" .. version }, { text = true }):wait()
            end)
            local home = ok and result.code == 0 and vim.trim(result.stdout) or ""
            java_homes[version] = home ~= "" and home or false
        end
        if java_homes[version] then
            return java_homes[version]
        end
    end
end

--- Filetype -> LSP servers expected to attach to its buffers. Filled by setup_fallback_keymaps.
---@type table<string, string[]>
local expected_servers = {}

--- Returns a keymap rhs that explains why an LSP keymap does nothing in this buffer.
---@param bufnr integer
---@return function
local function lsp_unavailable(bufnr)
    return function()
        local ft = vim.bo[bufnr].filetype
        local servers = expected_servers[ft] or {}
        local expected = #servers > 0 and (" (expected " .. table.concat(servers, ", ") .. ")") or ""
        vim.notify(
            ("No language server is attached for %s%s, so LSP keymaps do nothing here. It may still be starting, or it failed to start: see :LspInfo and :LspLog."):format(
                ft,
                expected
            ),
            vim.log.levels.WARN,
            { title = "LSP" }
        )
    end
end

--- Sets a keymap with default options.
--- @param modes string|string[]
--- @param lhs string|false passing something other than a string disables the keymap
--- @param rhs string|function
--- @param set_opts? table
local function set_keymap(modes, lhs, rhs, set_opts)
    if type(lhs) ~= "string" then
        return
    end
    local defaults = { noremap = true, silent = true }
    vim.keymap.set(modes, lhs, rhs, vim.tbl_deep_extend("force", defaults, set_opts or {}))
end

--- Sets the keymaps that don't need an attached server (diagnostics, :LspInfo). They are
--- global, so they also work in buffers whose server failed to start.
--- @param opts table nvim-lspconfig opts (uses `keymap`)
-- stylua: ignore
function M.setup_keymaps(opts)
    set_keymap(
        "n",
        opts.keymap.lsp_info,
        '<cmd>LspInfo<cr>',
        { desc = "LSP: server [i]nfo" }
    )
    set_keymap(
        "n",
        opts.keymap.jump_to_prev_diagnostic,
        function() vim.diagnostic.jump({ count = -1, float = true }) end,
        { desc = "LSP: jump to previous [d]iagnostic" }
    )
    set_keymap(
        "n",
        opts.keymap.jump_to_next_diagnostic,
        function() vim.diagnostic.jump({ count = 1, float = true }) end,
        { desc = "LSP: jump to next [d]iagnostic" }
    )
    set_keymap(
        "n",
        opts.keymap.diagnostic_explain,
        vim.diagnostic.open_float,
        { desc = "LSP: [d]iagnostic [e]xplain" }
    )
    set_keymap(
        "n",
        opts.keymap.diagnostics_to_quickfix,
        vim.diagnostic.setloclist,
        { desc = "LSP: add buffer diagnostics to [q]uickfix" }
    )
    set_keymap(
        "n",
        opts.keymap.toggle_diagnostics,
        function() vim.diagnostic.enable(not vim.diagnostic.is_enabled()) end,
        { desc = "[d]iagnostics [t]oggle" }
    )
end

--- Sets the buffer-local keymaps that need an attached server. With `fallback`, each one
--- notifies that no server is attached instead (see setup_fallback_keymaps).
-- stylua: ignore
local function on_attach(_client, bufnr, opts, fallback)
    --- @param modes string|string[]
    --- @param lhs string
    --- @param rhs string|function
    --- @param set_opts table
    local function set(modes, lhs, rhs, set_opts)
        set_opts = vim.tbl_extend("force", set_opts, { buffer = bufnr })
        if fallback then
            rhs = lsp_unavailable(bufnr)
            set_opts.desc = set_opts.desc .. " (no LSP attached)"
        end
        set_keymap(modes, lhs, rhs, set_opts)
    end
    -- clean up default neovim LSP keymaps
    pcall(vim.keymap.del, "n", "gra")
    pcall(vim.keymap.del, "x", "gra")
    pcall(vim.keymap.del, "n", "gri")
    pcall(vim.keymap.del, "n", "grn")
    pcall(vim.keymap.del, "n", "grr")

    -- Navigation
    set(
        "n",
        opts.keymap.go_to_declaration,
        vim.lsp.buf.declaration,
        { desc = "LSP: [g]o to [D]eclaration" }
    )
    set(
        "n",
        opts.keymap.go_to_definition,
        vim.lsp.buf.definition,
        { desc = "LSP: [g]o to [d]efinition" }
    )
    set(
        "n",
        opts.keymap.go_to_implementation,
        vim.lsp.buf.implementation,
        { desc = "LSP: [g]o to [i]mplementation" }
    )
    set(
        "n",
        opts.keymap.go_to_references,
        vim.lsp.buf.references,
        { desc = "LSP: [g]o to [r]eferences" }
    )

    -- Information
    set(
        "n",
        opts.keymap.hover,
        function() vim.lsp.buf.hover({ border = "rounded" }) end,
        { desc = "LSP: Hover" }
    )
    set(
        { "n", "i" },
        opts.keymap.signature_help,
        function() vim.lsp.buf.signature_help({ border = "rounded" }) end,
        { desc = "LSP: Signature help" }
    )
    set(
        "n",
        opts.keymap.toggle_inlay_hints,
        function() vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled()) end,
        { desc = "LSP: Toggle inlay hints" }
    )
    set(
        "n",
        opts.keymap.document_symbols,
        vim.lsp.buf.document_symbol,
        { desc = "LSP: [d]ocument [s]ymbol" }
    )
    set(
        "n",
        opts.keymap.type_definition,
        vim.lsp.buf.type_definition,
        { desc = "LSP: type [D]efinition" }
    )
    set(
        "n",
        opts.keymap.lsp_code_format,
        vim.lsp.buf.format,
        { desc = "LSP: [c]ode [f]ormat" }
    )
    -- Refactoring
    set(
        "n",
        opts.keymap.lsp_rename,
        vim.lsp.buf.rename,
        { desc = "LSP: [r]ename" }
    )
    set(
        "n",
        opts.keymap.lsp_code_action,
        vim.lsp.buf.code_action,
        { desc = "LSP: [c]ode [a]ction" }
    )

    -- Workspaces
    set(
        "n",
        opts.keymap.workspace_add_folder,
        vim.lsp.buf.add_workspace_folder,
        { desc = "LSP: [w]orkspace [a]dd folder" }
    )
    set(
        "n",
        opts.keymap.workspace_remove_folder,
        vim.lsp.buf.remove_workspace_folder,
        { desc = "LSP: [w]orkspace [r]emove folder" }
    )
    set(
        "n",
        opts.keymap.workspace_list_folders,
        function()
            vim.print(vim.inspect(vim.lsp.buf.list_workspace_folders()))
        end,
        { desc = "LSP: [w]orkspace [l]ist folders" }
    )
    set(
        "n",
        opts.keymap.workspace_symbols,
        vim.lsp.buf.workspace_symbol,
        { desc = "LSP: [w]orkspace [s]ymbol" }
    )
end

--- Sets fallback LSP keymaps in buffers whose filetype expects a language server, so the keys
--- explain that no server is attached instead of doing nothing (or erroring). When a server
--- attaches, on_attach replaces them; when the last one detaches, they come back.
---@param opts table nvim-lspconfig opts (uses `keymap`)
---@param servers_by_ft table<string, string[]> filetype -> servers expected to attach
function M.setup_fallback_keymaps(opts, servers_by_ft)
    expected_servers = servers_by_ft

    local function apply(buf)
        if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
            return
        end
        if not expected_servers[vim.bo[buf].filetype] then
            return
        end
        if #vim.lsp.get_clients({ bufnr = buf }) > 0 then
            return -- a server is attached; don't overwrite its keymaps
        end
        on_attach(nil, buf, opts, true)
    end

    local group = vim.api.nvim_create_augroup("lsp_fallback_keymaps", { clear = true })
    vim.api.nvim_create_autocmd("FileType", {
        group = group,
        callback = function(ev)
            apply(ev.buf)
        end,
    })
    vim.api.nvim_create_autocmd("LspDetach", {
        group = group,
        callback = function(ev)
            -- The detaching client is still listed during LspDetach, so check afterwards.
            vim.schedule(function()
                apply(ev.buf)
            end)
        end,
    })

    -- This runs after startup, so buffers opened from the command line already had FileType.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            apply(buf)
        end
    end
end

function M.setup_on_attach(opts)
    return vim.api.nvim_create_autocmd("LspAttach", {
        callback = function(args)
            local buffer = args.buf ---@type number
            local client = vim.lsp.get_client_by_id(args.data.client_id)
            if client then
                on_attach(client, buffer, opts)
            end
        end,
    })
end

return M
