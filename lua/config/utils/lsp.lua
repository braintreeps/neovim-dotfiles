local Utils = require("config.utils")

local M = {}

-- Tracks what filetypes we've completed on-demand LSP setup for
local processed_filetypes = {}
-- Filetype -> set of Mason packages its tooling requested this session
---@type table<string, table<string, true>>
local requested_packages = {}

--- The Mason packages a `filetype_tooling` entry installs: its `tools`, plus the Mason package of
--- each of its `servers` (`server_defs[name].mason`, defaulting to the server name; false means
--- not installed through Mason). Gem servers are installed by gem_install.nvim, not Mason.
---@param tooling table `filetype_tooling` entry
---@param server_defs table<string, table>
---@return table<string, true>
function M.mason_packages(tooling, server_defs)
    local packages = {}
    for _, tool in ipairs(tooling.tools or {}) do
        packages[tool] = true
    end
    for _, server in ipairs(tooling.servers or {}) do
        local mason = (server_defs[server] or {}).mason
        if mason ~= false then
            packages[mason or server] = true
        end
    end
    return packages
end

--- Re-fires FileType in each loaded buffer whose filetype requested Mason package `pkg_name`, so a
--- newly installed server or tool attaches. Each buffer is made current while its handlers run,
--- because ftplugins and other handlers act on the current buffer.
---@param pkg_name string
function M.refire_filetype_for_package(pkg_name)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        local packages = vim.api.nvim_buf_is_loaded(buf) and requested_packages[vim.bo[buf].filetype]
        if packages and packages[pkg_name] then
            vim.api.nvim_buf_call(buf, function()
                vim.api.nvim_exec_autocmds("FileType", { buffer = buf, modeline = false })
            end)
        end
    end
end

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

    -- Gems sharing a bundle install show its progress under the first one to ask. Sorting
    -- descending puts ruby-lsp before rubocop, so the display is ruby-lsp's.
    local names = vim.tbl_keys(gems)
    table.sort(names, function(a, b)
        return a > b
    end)
    for _, gem_name in ipairs(names) do
        local server = gems[gem_name]
        gem_install.install(gem_name, function(installed)
            if installed then
                configure_gem_server(server)
            end
        end)
    end
end

--- The project root for a buffer in a project set up for Sorbet: a sorbet/config, `bundle` to run
--- it, and sorbet-static in the project's Gemfile.lock. nil anywhere else, so Sorbet isn't started
--- where it would exit at once, again for every Ruby buffer opened there.
---@param bufnr integer
---@return string?
function M.sorbet_root(bufnr)
    local file = vim.api.nvim_buf_get_name(bufnr)
    local config = vim.fs.find("sorbet/config", { upward = true, path = vim.fs.dirname(file) })[1]
    if not config or vim.fn.executable("bundle") == 0 then
        return nil
    end
    -- vim.fs.root would give the sorbet/ directory, not the project
    local root = vim.fs.dirname(vim.fs.dirname(config))
    local lockfile = root .. "/Gemfile.lock"
    if vim.fn.filereadable(lockfile) == 0 then
        return nil
    end
    for _, line in ipairs(vim.fn.readfile(lockfile)) do
        if line:match("^%s+sorbet%-static%s") or line:match("^%s+sorbet%-static$") then
            return root
        end
    end
end

--- Configures and enables a server from `server_defs` that isn't in `filetype_tooling`, because its
--- `root_dir` decides where it runs (e.g. sorbet). Does nothing when its definition is false or
--- missing, which is how a personal config turns it off.
---@param server string
---@param server_defs table<string, table|false>
---@param capabilities? table
---@return boolean enabled
function M.enable_server(server, server_defs, capabilities)
    local def = server_defs[server]
    if not def then
        return false
    end
    vim.lsp.config(server, vim.tbl_deep_extend("force", { capabilities = capabilities }, def))
    vim.lsp.enable(server)
    return true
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
    requested_packages[ft] = M.mason_packages(config, lsp_opts.server_defs or {})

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

-- version -> JDK home; found JDKs stay cached for the session
local java_homes = {}
-- version -> time (vim.uv.now(), ms) of the last lookup that found no JDK
local java_misses = {}
-- How long a miss is cached. `mise where` takes tens of ms when the JDK is missing, and a Java
-- buffer looks up several versions, so this keeps repeated FileType events from re-running it
-- while still picking up a JDK installed mid-session.
local JAVA_MISS_TTL_MS = 30000

--- The project root for a Java file or buffer: the nearest directory with a Gradle or Maven
--- wrapper, else the git repository, else nil.
---@param source integer|string buffer number or file path
---@return string?
function M.java_root(source)
    return vim.fs.root(source, { { "gradlew", "mvnw" }, ".git" })
end

--- Returns the home of the first mise-managed JDK among `versions`, or nil when mise has none.
--- Found JDKs are cached for the session, misses for JAVA_MISS_TTL_MS.
---@param versions string[]
---@return string?
function M.java_home(versions)
    for _, version in ipairs(versions) do
        local missed = java_misses[version]
        if not java_homes[version] and not (missed and vim.uv.now() - missed < JAVA_MISS_TTL_MS) then
            local ok, result = pcall(function()
                return vim.system({ "mise", "where", "java@" .. version }, { text = true }):wait()
            end)
            local home = ok and result.code == 0 and vim.trim(result.stdout) or ""
            if home ~= "" then
                java_homes[version] = home
                java_misses[version] = nil
            else
                java_misses[version] = vim.uv.now()
            end
        end
        if java_homes[version] then
            return java_homes[version]
        end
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

---@param bufnr integer
local function open_diagnostic_float(_, bufnr)
    vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
end

--- Sets the keymaps that don't need an attached server (diagnostics, :LspInfo). They are
--- global, so they also work in buffers whose server failed to start.
--- @param opts table nvim-lspconfig opts (uses `keymap`)
-- stylua: ignore
function M.setup_keymaps(opts)
    -- Remove Neovim's default LSP keymaps (global, so once is enough)
    pcall(vim.keymap.del, "n", "gra")
    pcall(vim.keymap.del, "x", "gra")
    pcall(vim.keymap.del, "n", "gri")
    pcall(vim.keymap.del, "n", "grn")
    pcall(vim.keymap.del, "n", "grr")
    pcall(vim.keymap.del, "n", "grt")
    pcall(vim.keymap.del, "n", "grx")

    set_keymap(
        "n",
        opts.keymap.lsp_info,
        '<cmd>LspInfo<cr>',
        { desc = "LSP: server [i]nfo" }
    )
    set_keymap(
        "n",
        opts.keymap.jump_to_prev_diagnostic,
        function() vim.diagnostic.jump({ count = -1, on_jump = open_diagnostic_float }) end,
        { desc = "LSP: jump to previous [d]iagnostic" }
    )
    set_keymap(
        "n",
        opts.keymap.jump_to_next_diagnostic,
        function() vim.diagnostic.jump({ count = 1, on_jump = open_diagnostic_float }) end,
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

---@class LspKeymap
---@field modes string[]
---@field lhs string|false
---@field rhs function
---@field desc string
---@field method? string LSP method a client must support for the keymap to work; nil means any client

--- The buffer-local keymaps that need an attached server, each with the LSP method it uses.
---@param opts table nvim-lspconfig opts (uses `keymap`)
---@return LspKeymap[]
-- stylua: ignore
local function lsp_keymaps(opts)
    local keymaps = {}
    --- @param modes string|string[]
    --- @param lhs string|false
    --- @param rhs function
    --- @param desc string
    --- @param method? string
    local function add(modes, lhs, rhs, desc, method)
        keymaps[#keymaps + 1] = {
            modes = type(modes) == "table" and modes or { modes },
            lhs = lhs,
            rhs = rhs,
            desc = desc,
            method = method,
        }
    end

    -- Navigation
    add(
        "n",
        opts.keymap.go_to_declaration,
        vim.lsp.buf.declaration,
        "LSP: [g]o to [D]eclaration",
        "textDocument/declaration"
    )
    add(
        "n",
        opts.keymap.go_to_definition,
        vim.lsp.buf.definition,
        "LSP: [g]o to [d]efinition",
        "textDocument/definition"
    )
    add(
        "n",
        opts.keymap.go_to_implementation,
        vim.lsp.buf.implementation,
        "LSP: [g]o to [i]mplementation",
        "textDocument/implementation"
    )
    add(
        "n",
        opts.keymap.go_to_references,
        vim.lsp.buf.references,
        "LSP: [g]o to [r]eferences",
        "textDocument/references"
    )

    -- Information
    add(
        "n",
        opts.keymap.hover,
        function() vim.lsp.buf.hover({ border = "rounded" }) end,
        "LSP: Hover",
        "textDocument/hover"
    )
    add(
        { "n", "i" },
        opts.keymap.signature_help,
        function() vim.lsp.buf.signature_help({ border = "rounded" }) end,
        "LSP: Signature help",
        "textDocument/signatureHelp"
    )
    add(
        "n",
        opts.keymap.toggle_inlay_hints,
        function() vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled()) end,
        "LSP: Toggle inlay hints",
        "textDocument/inlayHint"
    )
    add(
        "n",
        opts.keymap.document_symbols,
        vim.lsp.buf.document_symbol,
        "LSP: [d]ocument [s]ymbol",
        "textDocument/documentSymbol"
    )
    add(
        "n",
        opts.keymap.type_definition,
        vim.lsp.buf.type_definition,
        "LSP: type [D]efinition",
        "textDocument/typeDefinition"
    )
    add(
        "n",
        opts.keymap.lsp_code_format,
        vim.lsp.buf.format,
        "LSP: [c]ode [f]ormat",
        "textDocument/formatting"
    )
    -- Refactoring
    add(
        "n",
        opts.keymap.lsp_rename,
        vim.lsp.buf.rename,
        "LSP: [r]ename",
        "textDocument/rename"
    )
    add(
        "n",
        opts.keymap.lsp_code_action,
        vim.lsp.buf.code_action,
        "LSP: [c]ode [a]ction",
        "textDocument/codeAction"
    )

    -- Workspaces
    add(
        "n",
        opts.keymap.workspace_add_folder,
        vim.lsp.buf.add_workspace_folder,
        "LSP: [w]orkspace [a]dd folder"
    )
    add(
        "n",
        opts.keymap.workspace_remove_folder,
        vim.lsp.buf.remove_workspace_folder,
        "LSP: [w]orkspace [r]emove folder"
    )
    add(
        "n",
        opts.keymap.workspace_list_folders,
        function() vim.print(vim.inspect(vim.lsp.buf.list_workspace_folders())) end,
        "LSP: [w]orkspace [l]ist folders"
    )
    add(
        "n",
        opts.keymap.workspace_symbols,
        vim.lsp.buf.workspace_symbol,
        "LSP: [w]orkspace [s]ymbol",
        "workspace/symbol"
    )
    return keymaps
end

--- Filetype -> LSP servers expected to attach to its buffers: `filetype_tooling` entries with
--- `servers` or `gems`, plus `external_servers` (servers started elsewhere, such as jdtls).
---@param opts table nvim-lspconfig opts
---@return table<string, string[]>
function M.servers_by_filetype(opts)
    local servers_by_ft = vim.deepcopy(opts.external_servers or {})
    for ft, tooling in pairs(opts.filetype_tooling or {}) do
        local servers = vim.list_extend({}, tooling.servers or {})
        local gem_servers = vim.tbl_values(tooling.gems or {})
        table.sort(gem_servers)
        vim.list_extend(servers, gem_servers)
        if #servers > 0 then
            servers_by_ft[ft] = vim.list_extend(servers_by_ft[ft] or {}, servers)
        end
    end
    return servers_by_ft
end

--- Attached clients that support `method` (any attached client when `method` is nil).
---@param bufnr integer
---@param method? string
---@return vim.lsp.Client[]
local function supporting_clients(bufnr, method)
    return vim.lsp.get_clients({ bufnr = bufnr, method = method })
end

--- Explains why an LSP keymap can't run in this buffer: no server is attached, or none of the
--- attached ones supports the keymap's method. Names the expected servers that aren't attached.
---@param bufnr integer
---@param keymap LspKeymap
---@param expected string[]
local function notify_unavailable(bufnr, keymap, expected)
    local ft = vim.bo[bufnr].filetype
    local attached = vim.tbl_map(function(client)
        return client.name
    end, vim.lsp.get_clients({ bufnr = bufnr }))
    local missing = vim.tbl_filter(function(name)
        return not vim.list_contains(attached, name)
    end, expected)

    local message
    if #attached == 0 then
        local expected_note = #expected > 0 and (" (expected " .. table.concat(expected, ", ") .. ")") or ""
        message = ("No language server is attached for %s%s, so LSP keymaps do nothing here. It may still be starting, or it failed to start: see :LspInfo and :LspLog."):format(
            ft,
            expected_note
        )
    else
        message = ("The language servers attached for %s (%s) don't support %s."):format(
            ft,
            table.concat(attached, ", "),
            keymap.method
        )
        if #missing > 0 then
            message = message
                .. (" Not attached: %s. It may still be starting, or it failed to start: see :LspInfo and :LspLog."):format(
                    table.concat(missing, ", ")
                )
        end
    end
    vim.notify(message, vim.log.levels.WARN, { title = "LSP" })
end

--- Sets buffer-local LSP keymaps, and keeps them in step with the buffer's filetype and its
--- attached servers.
---
--- A buffer gets the normal-mode keymaps when a server is attached, or when its filetype expects
--- one (see servers_by_filetype). Each keymap checks when pressed whether an attached server
--- supports its method; if none does, it explains why (no server attached, or which expected
--- servers are missing) instead of failing silently. Insert-mode keymaps are only set while an
--- attached server supports them, so Vim's own insert-mode keys (such as <C-k> for digraphs)
--- keep working otherwise. Buffers that neither expect nor have a server keep Vim's own keys.
---@param opts table nvim-lspconfig opts (uses `keymap`, `filetype_tooling`, `external_servers`)
function M.setup_buffer_keymaps(opts)
    local servers_by_ft = M.servers_by_filetype(opts)
    local keymaps = lsp_keymaps(opts)
    ---@type table<integer, {mode: string, lhs: string, callback: function}[]> buffer -> keymaps this module set
    local installed = {}

    --- Deletes the keymaps this module set in `buf`, skipping any that something else (an
    --- ftplugin, the user) has replaced since.
    local function remove_installed(buf)
        local maps = installed[buf] or {}
        installed[buf] = nil
        if #maps == 0 or not vim.api.nvim_buf_is_valid(buf) then
            return
        end
        vim.api.nvim_buf_call(buf, function()
            for _, map in ipairs(maps) do
                local current = vim.fn.maparg(map.lhs, map.mode, false, true)
                if current.buffer == 1 and current.callback == map.callback then
                    vim.keymap.del(map.mode, map.lhs, { buf = buf })
                end
            end
        end)
    end

    local function refresh(buf)
        remove_installed(buf)
        if not vim.api.nvim_buf_is_valid(buf) then
            return
        end

        local expected = vim.bo[buf].buftype == "" and servers_by_ft[vim.bo[buf].filetype] or nil
        local attached = #vim.lsp.get_clients({ bufnr = buf }) > 0
        if not expected and not attached then
            return
        end

        local maps = {}
        for _, keymap in ipairs(keymaps) do
            if type(keymap.lhs) == "string" then
                local supported = #supporting_clients(buf, keymap.method) > 0
                for _, mode in ipairs(keymap.modes) do
                    if mode == "i" then
                        if supported then
                            set_keymap(mode, keymap.lhs, keymap.rhs, { buf = buf, desc = keymap.desc })
                            maps[#maps + 1] = { mode = mode, lhs = keymap.lhs, callback = keymap.rhs }
                        end
                    else
                        local desc = keymap.desc or ""
                        if not attached then
                            desc = desc .. " (no LSP attached)"
                        elseif not supported then
                            desc = desc .. " (not supported by attached LSP)"
                        end
                        -- Check support when pressed: servers can register methods after attaching
                        local function callback()
                            if #supporting_clients(buf, keymap.method) > 0 then
                                keymap.rhs()
                            else
                                notify_unavailable(buf, keymap, expected or {})
                            end
                        end
                        set_keymap(mode, keymap.lhs, callback, { buf = buf, desc = desc })
                        maps[#maps + 1] = { mode = mode, lhs = keymap.lhs, callback = callback }
                    end
                end
            end
        end
        installed[buf] = maps
    end

    local group = vim.api.nvim_create_augroup("lsp_buffer_keymaps", { clear = true })
    vim.api.nvim_create_autocmd({ "FileType", "LspAttach" }, {
        group = group,
        callback = function(ev)
            refresh(ev.buf)
        end,
    })
    vim.api.nvim_create_autocmd("LspDetach", {
        group = group,
        callback = function(ev)
            -- The detaching client is still listed during LspDetach, so check afterwards.
            vim.schedule(function()
                refresh(ev.buf)
            end)
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(ev)
            installed[ev.buf] = nil
        end,
    })

    -- This runs after startup, so buffers opened from the command line already had FileType.
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then
            refresh(buf)
        end
    end
end

return M
