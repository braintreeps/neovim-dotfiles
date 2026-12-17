-- Checks the buffer-local LSP keymaps through FileType, LspAttach and LspDetach, using in-process
-- stub servers: keymaps that explain a missing server, per-method support, insert-mode keys, and
-- cleanup when a buffer stops qualifying.
-- Run from the repo root: nvim --clean --headless -l scripts/ci/check_lsp_keymaps.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root)
-- `nvim -l` without --clean, as CI runs it, starts with filetype plugins off; the ftplugin/sql.lua
-- check needs them
vim.cmd("filetype plugin on")

local lsp_utils = require("config.utils.lsp")
local lsp_contract = require("config.utils.lsp_contract")

local failures = {}
local function check(cond, msg)
    if not cond then
        failures[#failures + 1] = msg
    end
end

-- The real opts, with the java.lua fragment merged in the way lazy.nvim merges spec opts
local opts = assert(lsp_contract.plugin_opts("neovim/nvim-lspconfig"), "nvim-lspconfig spec not found")
for _, spec in ipairs(require("plugins.java")) do
    if spec[1] == "neovim/nvim-lspconfig" then
        opts = vim.tbl_deep_extend("force", opts, spec.opts)
    end
end

local servers_by_ft = lsp_utils.servers_by_filetype(opts)
check(vim.deep_equal(servers_by_ft.java, { "jdtls" }), "java expects jdtls (external_servers from java.lua)")
check(vim.deep_equal(servers_by_ft.ruby, { "rubocop", "ruby_lsp" }), "ruby expects its gem servers")
check(servers_by_ft.markdown == nil, "markdown expects no server")

local notifications = {}
vim.notify = function(msg)
    notifications[#notifications + 1] = msg
end

--- Starts an in-process server named `name` advertising `capabilities`; records requests it gets.
local requests = {}
local function start_stub(name, capabilities, bufnr)
    return vim.lsp.start({
        name = name,
        root_dir = root,
        cmd = function(dispatchers)
            local closing, next_id = false, 0
            return {
                request = function(method, _, callback)
                    next_id = next_id + 1
                    requests[#requests + 1] = name .. " " .. method
                    vim.schedule(function()
                        callback(nil, method == "initialize" and { capabilities = capabilities } or nil)
                    end)
                    return true, next_id
                end,
                notify = function(method)
                    if method == "exit" then
                        closing = true
                        dispatchers.on_exit(0, 15)
                    end
                    return true
                end,
                is_closing = function()
                    return closing
                end,
                terminate = function()
                    if not closing then
                        closing = true
                        dispatchers.on_exit(0, 15)
                    end
                end,
            }
        end,
    }, { bufnr = bufnr })
end

local function mapping(bufnr, lhs, mode)
    local found
    vim.api.nvim_buf_call(bufnr, function()
        local map = vim.fn.maparg(lhs, mode or "n", false, true)
        if map.buffer == 1 then
            found = map
        end
    end)
    return found
end

local function press(bufnr, lhs)
    local map = assert(mapping(bufnr, lhs), "no buffer mapping for " .. lhs)
    vim.api.nvim_buf_call(bufnr, map.callback)
end

local function wait_for(cond, what)
    check(vim.wait(5000, cond, 10), "timed out waiting for " .. what)
end

lsp_utils.setup_keymaps(opts)

-- Neovim's default gr* keymaps are removed, so the buffer-local gr doesn't wait for a longer match
for _, lhs in ipairs({ "gra", "gri", "grn", "grr", "grt", "grx" }) do
    check(vim.fn.maparg(lhs, "n") == "", "Neovim's default " .. lhs .. " keymap is removed")
end

-- ]d jumps to the next diagnostic and opens its float, without a deprecated diagnostic option
local deprecated = {}
local deprecate = vim.deprecate
vim.deprecate = function(name)
    deprecated[#deprecated + 1] = name
end
local diag_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_set_current_buf(diag_buf)
vim.api.nvim_buf_set_lines(diag_buf, 0, -1, false, { "one", "two" })
vim.diagnostic.set(vim.api.nvim_create_namespace("check_lsp_keymaps"), diag_buf, {
    { lnum = 1, col = 0, message = "broken", severity = vim.diagnostic.severity.ERROR },
})
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.fn.maparg("]d", "n", false, true).callback()
local function floats()
    return vim.tbl_filter(function(win)
        return vim.api.nvim_win_get_config(win).relative ~= ""
    end, vim.api.nvim_list_wins())
end
check(vim.api.nvim_win_get_cursor(0)[1] == 2, "]d moves to the next diagnostic")
wait_for(function()
    return #floats() == 1
end, "]d to open the diagnostic float")
check(#deprecated == 0, "]d uses no deprecated option: " .. table.concat(deprecated, ", "))
for _, win in ipairs(floats()) do
    vim.api.nvim_win_close(win, true)
end
vim.deprecate = deprecate

-- A buffer that already had FileType when setup runs (as when opened from the command line)
local early = vim.api.nvim_create_buf(true, false)
vim.bo[early].filetype = "java"

lsp_utils.setup_buffer_keymaps(opts)
check(mapping(early, "gd") ~= nil, "existing java buffer gets keymaps at setup")

-- Filetype expects a server, none attached: keymaps explain, insert-mode keys are left alone
local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "greet" }) -- gd needs a word under the cursor
vim.bo[buf].filetype = "ruby"
local gd = mapping(buf, "gd")
check(gd and gd.desc:find("(no LSP attached)", 1, true), "ruby buffer without server gets explaining gd")
check(mapping(buf, "<C-k>", "i") == nil, "insert-mode <C-k> is left to Vim without a server")
press(buf, "gd")
check(
    notifications[#notifications] and notifications[#notifications]:find("expected rubocop, ruby_lsp", 1, true),
    "gd without server names the expected servers"
)

-- A server that doesn't support definition attaches: gd explains which server is missing
local rubocop = start_stub("rubocop", { documentFormattingProvider = true }, buf)
wait_for(function()
    return #vim.lsp.get_clients({ bufnr = buf }) == 1
end, "rubocop stub to attach")
check(mapping(buf, "gd").desc:find("(not supported by attached LSP)", 1, true), "gd marked unsupported")
notifications = {}
press(buf, "gd")
check(
    notifications[1] and notifications[1]:find("(rubocop) don't support textDocument/definition", 1, true),
    "gd names the attached server that lacks definition"
)
check(notifications[1] and notifications[1]:find("Not attached: ruby_lsp", 1, true), "gd names ruby_lsp as missing")
press(buf, "<Leader>cf")
wait_for(function()
    return vim.list_contains(requests, "rubocop textDocument/formatting")
end, "<Leader>cf to send formatting to rubocop")

-- A server that supports definition and signature help attaches: the keys reach it
local ruby_lsp = start_stub("ruby_lsp", { definitionProvider = true, signatureHelpProvider = {} }, buf)
wait_for(function()
    return #vim.lsp.get_clients({ bufnr = buf }) == 2
end, "ruby_lsp stub to attach")
check(mapping(buf, "gd").desc == "LSP: [g]o to [d]efinition", "gd has its plain desc once supported")
check(mapping(buf, "<C-k>", "i") ~= nil, "insert-mode <C-k> set once a server supports signature help")
press(buf, "gd")
wait_for(function()
    return vim.list_contains(requests, "ruby_lsp textDocument/definition")
end, "gd to send definition to ruby_lsp")

-- Both servers detach: the explaining keymaps come back and insert-mode <C-k> goes away
vim.lsp.get_client_by_id(ruby_lsp):stop(true)
vim.lsp.get_client_by_id(rubocop):stop(true)
wait_for(function()
    local map = mapping(buf, "gd")
    return map and map.desc:find("(no LSP attached)", 1, true) ~= nil
end, "explaining gd to return after detach")
check(mapping(buf, "<C-k>", "i") == nil, "insert-mode <C-k> removed after detach")

-- The buffer changes to a filetype that expects no server: Vim's own keys come back
vim.bo[buf].filetype = "markdown"
check(mapping(buf, "gd") == nil and mapping(buf, "K") == nil, "keymaps removed when filetype stops qualifying")

-- Cleanup leaves mappings that something else set since: ftplugin/sql.lua sets gd on FileType
-- before this module's FileType autocmd runs, and a user mapping replaces K
local sql_buf = vim.api.nvim_create_buf(true, false)
vim.bo[sql_buf].filetype = "ruby"
vim.keymap.set("n", "K", "<Nop>", { buf = sql_buf, desc = "user K" })
vim.bo[sql_buf].filetype = "sql"
local sql_gd = mapping(sql_buf, "gd")
check(sql_gd and sql_gd.desc:find("^SQL:"), "ftplugin/sql.lua gd survives a ruby -> sql filetype change")
local user_k = mapping(sql_buf, "K")
check(user_k and user_k.desc == "user K", "a buffer mapping set by someone else survives cleanup")

-- A disabled keymap (opts.keymap value false) is not set
local no_gd = vim.deepcopy(opts)
no_gd.keymap.go_to_definition = false
lsp_utils.setup_buffer_keymaps(no_gd)
local plain = vim.api.nvim_create_buf(true, false)
vim.bo[plain].filetype = "lua"
check(mapping(plain, "gd") == nil and mapping(plain, "K") ~= nil, "disabled keymap is skipped")

if #failures > 0 then
    io.stderr:write("LSP keymap checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("LSP keymap lifecycle checks pass")
