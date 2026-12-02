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

---`name` from a venv directory called `venv_dir` in `dirname` or a parent of it. The search stops at
---the enclosing git root, so a stray venv in `$HOME` or above the repo is never used. Outside a git
---repo only `dirname` itself is checked.
---@param name string
---@param venv_dir string
---@param dirname string
---@return string?
function M.project_venv_executable(name, venv_dir, dirname)
    dirname = vim.fs.normalize(dirname)
    local root = vim.fs.root(dirname, ".git") or dirname
    local dir = dirname
    while dir do
        local found = in_venv(dir .. "/" .. venv_dir, name)
        if found then
            return found
        end
        if dir == root then
            return nil
        end
        local parent = vim.fs.dirname(dir)
        dir = parent ~= dir and parent or nil
    end
end

---Resolves `name` from, in order: the active venv, a project venv named in `opts.project_venvs`
---(searched upward from `opts.dirname`), then `PATH`.
---@param name string
---@param opts? { dirname?: string, project_venvs?: string[] }
---@return string? path
function M.find_executable(name, opts)
    opts = opts or {}
    local found = M.venv_executable(name)
    if found then
        return found
    end
    if opts.dirname then
        for _, venv_dir in ipairs(opts.project_venvs or {}) do
            found = M.project_venv_executable(name, venv_dir, opts.dirname)
            if found then
                return found
            end
        end
    end
    local on_path = vim.fn.exepath(name)
    if on_path ~= "" then
        return on_path
    end
end

return M
