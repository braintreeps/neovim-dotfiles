-- Tests config.utils.python's venv lookups against throwaway venv layouts.
-- Run from the repo root: nvim --clean --headless -l scripts/ci/check_python.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root)

local python = require("config.utils.python")

local failures = {}
local function check(label, got, want)
    if got ~= want then
        failures[#failures + 1] = ("%s: got %s, want %s"):format(label, vim.inspect(got), vim.inspect(want))
    end
end

local function make_exe(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({ "#!/bin/sh" }, path)
    vim.uv.fs_chmod(path, tonumber("755", 8))
end

local tmp = vim.fs.normalize(vim.fn.tempname())
-- <tmp>/sqlfluff-env           stray venv above the repo; must never be used
-- <tmp>/repo/.git
-- <tmp>/repo/sqlfluff-env      project venv
-- <tmp>/repo/a/b               buffer directory
-- <tmp>/active                 venv activated through $VIRTUAL_ENV
-- <tmp>/bare/.git              repo without its own venv
-- <tmp>/bare/d
-- <tmp>/norepo/c               directory outside any git repo
local tool = "check-python-fake-tool"
make_exe(tmp .. "/sqlfluff-env/bin/" .. tool)
vim.fn.mkdir(tmp .. "/repo/.git", "p")
make_exe(tmp .. "/repo/sqlfluff-env/bin/" .. tool)
vim.fn.mkdir(tmp .. "/repo/a/b", "p")
make_exe(tmp .. "/active/bin/" .. tool)
vim.fn.mkdir(tmp .. "/bare/.git", "p")
vim.fn.mkdir(tmp .. "/bare/d", "p")
vim.fn.mkdir(tmp .. "/norepo/c", "p")

local buf_dir = tmp .. "/repo/a/b"
local opts = { dirname = buf_dir, project_venvs = { "sqlfluff-env" } }
local project = tmp .. "/repo/sqlfluff-env/bin/" .. tool
local active = tmp .. "/active/bin/" .. tool

vim.env.VIRTUAL_ENV = nil
check("no active venv", python.venv_executable(tool), nil)
check("project venv found upward", python.project_venv_executable(tool, "sqlfluff-env", buf_dir), project)
check("search stops at git root", python.project_venv_executable(tool, "sqlfluff-env", tmp .. "/bare/d"), nil)
check("outside a repo only dirname", python.project_venv_executable(tool, "sqlfluff-env", tmp .. "/norepo/c"), nil)
check("find falls back to project venv", python.find_executable(tool, opts), project)
check("find without dirname or PATH", python.find_executable(tool), nil)

vim.env.VIRTUAL_ENV = tmp .. "/active"
check("active venv read at call time", python.venv_executable(tool), active)
check("active venv wins over project venv", python.find_executable(tool, opts), active)

vim.env.VIRTUAL_ENV = tmp .. "/missing"
check("active venv without the tool", python.find_executable(tool, opts), project)

vim.env.VIRTUAL_ENV = nil
check("PATH fallback", python.find_executable("sh"), vim.fn.exepath("sh"))

vim.fn.delete(tmp, "rf")

if #failures > 0 then
    io.stderr:write("config.utils.python checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("config.utils.python checks passed")
