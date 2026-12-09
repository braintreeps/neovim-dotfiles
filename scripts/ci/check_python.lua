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
-- <tmp>/active                 venv activated through $VIRTUAL_ENV
local tool = "check-python-fake-tool"
make_exe(tmp .. "/active/bin/" .. tool)
local active = tmp .. "/active/bin/" .. tool

vim.env.VIRTUAL_ENV = nil
check("no active venv", python.venv_executable(tool), nil)
check("find without a venv or PATH", python.find_executable(tool), nil)

vim.env.VIRTUAL_ENV = tmp .. "/active"
check("active venv read at call time", python.venv_executable(tool), active)
check("find prefers the active venv", python.find_executable(tool), active)

vim.env.VIRTUAL_ENV = tmp .. "/missing"
check("active venv without the tool", python.find_executable(tool), nil)
check("active venv without the tool falls back to PATH", python.find_executable("sh"), vim.fn.exepath("sh"))

vim.env.VIRTUAL_ENV = nil
check("PATH fallback", python.find_executable("sh"), vim.fn.exepath("sh"))

vim.fn.delete(tmp, "rf")

if #failures > 0 then
    io.stderr:write("config.utils.python checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("config.utils.python checks passed")
