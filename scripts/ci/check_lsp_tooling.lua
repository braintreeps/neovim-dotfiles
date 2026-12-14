-- Checks config.utils.lsp's on-demand tooling helpers: which Mason packages each filetype requests,
-- re-firing FileType after an install (only in buffers that need the package, with each buffer
-- current while its handlers run), and the JDK lookup cache.
-- Run from the repo root: nvim --clean --headless -l scripts/ci/check_lsp_tooling.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root)

-- No Mason here: record the installs ensure_for_filetype schedules instead of running them.
package.loaded["config.utils.mason"] = {
    install_tools = function() end,
    install_servers = function() end,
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

-- Mason packages: tools, plus each server's Mason package (default: the server name)
check(
    vim.deep_equal(lsp_utils.mason_packages(opts.filetype_tooling.python, opts.server_defs), {
        basedpyright = true,
        ruff = true,
    }),
    "python requests basedpyright and ruff"
)
check(
    vim.deep_equal(
        lsp_utils.mason_packages({ servers = { "a", "b", "c" } }, { a = { mason = "a-pkg" }, b = { mason = false } }),
        { ["a-pkg"] = true, c = true }
    ),
    "server Mason names: override, false (not from Mason), default"
)

-- FileType re-fire after an install
lsp_utils.ensure_for_filetype("java", opts)
lsp_utils.ensure_for_filetype("python", opts)

local function buffer(ft)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.bo[buf].filetype = ft
    return buf
end
local java_buf, python_buf = buffer("java"), buffer("python")
local other = buffer("markdown")
vim.api.nvim_set_current_buf(other)

local fired = {}
vim.api.nvim_create_autocmd("FileType", {
    callback = function(ev)
        fired[#fired + 1] = { buf = ev.buf, current = vim.api.nvim_get_current_buf() }
    end,
})

lsp_utils.refire_filetype_for_package("jdtls")
check(#fired == 1 and fired[1].buf == java_buf, "jdtls install re-fires FileType only in the java buffer")
check(fired[1] and fired[1].current == java_buf, "FileType handlers run with the java buffer current")
check(vim.api.nvim_get_current_buf() == other, "the current buffer is restored afterwards")

fired = {}
lsp_utils.refire_filetype_for_package("ruff")
check(#fired == 1 and fired[1].buf == python_buf, "ruff install re-fires FileType only in the python buffer")

fired = {}
lsp_utils.refire_filetype_for_package("stylua")
check(#fired == 0, "a package no open filetype requested re-fires nothing")

-- JDK lookups: a miss is cached for a while instead of re-running `mise where` on every call
local mise_calls = 0
vim.system = function()
    mise_calls = mise_calls + 1
    return {
        wait = function()
            return { code = 1, stdout = "", stderr = "missing" }
        end,
    }
end
check(lsp_utils.java_home({ "11" }) == nil, "missing JDK resolves to nil")
check(lsp_utils.java_home({ "11" }) == nil and mise_calls == 1, "a missed JDK lookup is cached")

if #failures > 0 then
    io.stderr:write("LSP tooling checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("LSP tooling checks pass")
