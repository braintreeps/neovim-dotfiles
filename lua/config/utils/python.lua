-- Finds executables installed in Python virtual environments.
local M = {}

local function is_windows()
    return vim.fn.has("win32") == 1
end

---Path of `name` inside the venv at `venv`, if it exists and is executable.
---@param venv string
---@param name string
---@return string?
local function in_venv(venv, name)
    local path = is_windows() and (venv .. "/Scripts/" .. name .. ".exe") or (venv .. "/bin/" .. name)
    path = vim.fs.normalize(path)
    if vim.fn.executable(path) == 1 then
        return path
    end
end

---`name` from the active virtual environment (`$VIRTUAL_ENV`), read at call time.
---@param name string
---@return string?
function M.venv_executable(name)
    local venv = vim.env.VIRTUAL_ENV
    if venv and venv ~= "" then
        return in_venv(venv, name)
    end
end

---Resolves `name` from the active venv, then `PATH`.
---@param name string
---@return string? path
function M.find_executable(name)
    local found = M.venv_executable(name)
    if found then
        return found
    end
    local on_path = vim.fn.exepath(name)
    if on_path ~= "" then
        return on_path
    end
end

return M
