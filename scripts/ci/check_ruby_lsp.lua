-- Checks the Ruby language server setup: ruby_lsp leaves linting and formatting to the rubocop
-- server, Sorbet starts only in projects that can run it (from their root, with their Gemfile, on
-- Neovim versions that don't pass the config to cmd), a server_defs entry set to false turns a
-- server off, and ruby-lsp asks gem_install first.
-- Run from the repo root: nvim --clean --headless -l scripts/ci/check_ruby_lsp.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root)

-- No Mason or gem_install here: record what ensure_for_filetype asks for instead
package.loaded["config.utils.mason"] = {
    install_tools = function() end,
    install_servers = function() end,
}
local gem_requests = {}
package.loaded["gem_install"] = {
    install = function(gem_name)
        gem_requests[#gem_requests + 1] = gem_name
    end,
}

local lsp_utils = require("config.utils.lsp")
local lsp_contract = require("config.utils.lsp_contract")

local failures = {}
local function check(cond, msg)
    if not cond then
        failures[#failures + 1] = msg
    end
end

local opts = assert(lsp_contract.plugin_opts("neovim/nvim-lspconfig"), "nvim-lspconfig spec not found")
local sorbet = opts.server_defs.sorbet

-- ruby_lsp: the rubocop server lints and formats, so ruby-lsp's RuboCop add-on doesn't repeat it
check(
    vim.deep_equal(opts.server_defs.ruby_lsp.init_options, { formatter = "none", linters = {} }),
    "ruby_lsp leaves linting and formatting to the rubocop server"
)
check(vim.json.encode(opts.server_defs.ruby_lsp.init_options.linters) == "[]", "ruby_lsp linters is sent as []")

-- Sorbet's root_dir: a sorbet/config, `bundle`, and sorbet-static in Gemfile.lock
local tmp = vim.fn.tempname()
local function project(name, files)
    local dir = tmp .. "/" .. name
    for path, lines in pairs(files) do
        vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. path), "p")
        vim.fn.writefile(lines, dir .. "/" .. path)
    end
    return dir
end
local lock = {
    "GEM",
    "  specs:",
    "    sorbet (0.5.1)",
    "      sorbet-static (= 0.5.1)",
    "    sorbet-static (0.5.1-x86_64-linux)",
}
local typed = project("typed", {
    ["sorbet/config"] = { "--dir", "." },
    ["Gemfile.lock"] = lock,
    ["app/models/thing.rb"] = { "# typed: true" },
})
local no_static = project("no_static", {
    ["sorbet/config"] = { "--dir", "." },
    ["Gemfile.lock"] = { "GEM", "  specs:", "    sorbet-runtime (0.5.1)" },
    ["app/thing.rb"] = {},
})
local no_lock = project("no_lock", { ["sorbet/config"] = { "--dir", "." }, ["app/thing.rb"] = {} })
local plain = project("plain", { ["Gemfile.lock"] = lock, ["app/thing.rb"] = {} })

local function buffer_for(path)
    local existing = vim.fn.bufnr(path)
    if existing ~= -1 then
        return existing
    end
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, path)
    return buf
end

local has_bundle = true
local executable = vim.fn.executable
vim.fn.executable = function(name)
    if name == "bundle" then
        return has_bundle and 1 or 0
    end
    return executable(name)
end

local function sorbet_root_for(path)
    local found
    sorbet.root_dir(buffer_for(path), function(dir)
        found = dir
    end)
    return found
end

check(sorbet_root_for(typed .. "/app/models/thing.rb") == typed, "sorbet starts at the root of a Sorbet project")
check(sorbet_root_for(no_static .. "/app/thing.rb") == nil, "sorbet skips a project without sorbet-static")
check(sorbet_root_for(no_lock .. "/app/thing.rb") == nil, "sorbet skips a project without Gemfile.lock")
check(sorbet_root_for(plain .. "/app/thing.rb") == nil, "sorbet skips a project without sorbet/config")
has_bundle = false
check(sorbet_root_for(typed .. "/app/models/thing.rb") == nil, "sorbet skips projects when bundle is missing")
has_bundle = true
check(vim.deep_equal(sorbet.filetypes, { "ruby" }), "sorbet only considers Ruby buffers")

-- Sorbet's cmd: the project root and its Gemfile, with or without the config argument
local started = {}
local rpc_start = vim.lsp.rpc.start
vim.lsp.rpc.start = function(cmd, _, spawn)
    started[#started + 1] = { cmd = cmd, cwd = spawn.cwd, gemfile = spawn.env and spawn.env.BUNDLE_GEMFILE }
    return {}
end
sorbet.cmd({}, { root_dir = typed })
vim.api.nvim_set_current_buf(buffer_for(typed .. "/app/models/other.rb"))
sorbet.cmd({}) -- Neovim before 0.11.3 calls cmd without the config
vim.lsp.rpc.start = rpc_start
for i, label in ipairs({ "with config", "without config" }) do
    local s = started[i] or {}
    check(vim.deep_equal(s.cmd, { "bundle", "exec", "srb", "tc", "--lsp" }), "sorbet cmd " .. label)
    check(s.cwd == typed, "sorbet runs in the project root " .. label)
    check(s.gemfile == typed .. "/Gemfile", "sorbet uses the project's Gemfile " .. label)
end

-- enable_server: a definition set to false (e.g. in a personal config) turns the server off
local configured, enabled = {}, {}
local lsp_config, lsp_enable = vim.lsp.config, vim.lsp.enable
vim.lsp.config = function(name, cfg)
    configured[name] = cfg
end
vim.lsp.enable = function(name)
    enabled[#enabled + 1] = name
end
check(not lsp_utils.enable_server("sorbet", { sorbet = false }, {}), "sorbet = false leaves it off")
check(#enabled == 0, "sorbet = false doesn't enable it")
check(lsp_utils.enable_server("sorbet", opts.server_defs, { marker = true }), "sorbet is enabled by default")
check(vim.deep_equal(enabled, { "sorbet" }), "enable_server enables sorbet")
check(configured.sorbet and configured.sorbet.capabilities.marker, "enable_server passes capabilities")
vim.lsp.config, vim.lsp.enable = lsp_config, lsp_enable

-- ruby-lsp asks gem_install first, so a shared bundle install shows its progress
vim.fn.executable = function()
    return 0
end
lsp_utils.ensure_for_filetype("ruby", opts)
vim.wait(2000, function()
    return #gem_requests == 2
end)
vim.fn.executable = executable
check(vim.deep_equal(gem_requests, { "ruby-lsp", "rubocop" }), "ruby-lsp asks gem_install before rubocop")

vim.fn.delete(tmp, "rf")
if #failures > 0 then
    io.stderr:write("Ruby LSP checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("Ruby LSP checks pass")
