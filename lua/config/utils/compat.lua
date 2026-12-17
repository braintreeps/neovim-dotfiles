-- The Neovim versions this config supports, and the behavior that differs between them. Code
-- outside this module targets `minimum`; anything that needs a newer version goes here with a
-- fallback, so dropping a version means editing only this file.
local M = {}

M.minimum = "0.12"
M.latest_stable = "0.13"

local has_013 = vim.fn.has("nvim-0.13") == 1

---@param version vim.Version
---@return string
local function format(version)
    local text = ("%d.%d.%d"):format(version.major, version.minor, version.patch)
    if type(version.prerelease) == "string" then
        text = text .. "-" .. version.prerelease
    end
    return text
end

---@alias CompatStatus "unsupported"|"previous"|"latest"|"development"

--- Where `version` sits in the support window, with a message saying so.
---@param version? vim.Version defaults to the running Neovim
---@return CompatStatus status
---@return string message
function M.status(version)
    version = version or vim.version()
    local release = { version.major, version.minor, 0 }
    local latest = vim.version.parse(M.latest_stable)
    if vim.version.lt(release, vim.version.parse(M.minimum)) then
        return "unsupported",
            ("Neovim %s is not supported. This config needs %s or newer."):format(format(version), M.minimum)
    elseif vim.version.lt(release, latest) then
        return "previous",
            ("Neovim %s is the previous stable release. Support ends when the next stable release ships, so upgrade to %s."):format(
                format(version),
                M.latest_stable
            )
    elseif vim.version.gt(release, latest) then
        return "development",
            ("Neovim %s is a development build. It's tested, but test failures on it don't block merges."):format(
                format(version)
            )
    end
    return "latest", ("Neovim %s is the latest stable release."):format(format(version))
end

--- Behavior that differs between supported versions, described for someone running `version`.
---@param version? vim.Version defaults to the running Neovim
---@return string[]
function M.notes(version)
    local status = M.status(version)
    if status == "unsupported" then
        return {}
    elseif status == "previous" then
        return {
            "On 0.13, Q adds cursors instead of replaying the last recorded macro (see |multicursor|). Replay macros there with @{register}, or @@ to repeat the last one.",
        }
    end
    return {
        "Q adds cursors (see |multicursor|). On 0.12 it replays the last recorded macro; here, replay macros with @{register}, or @@ to repeat the last one.",
    }
end

--- Whether the config should keep loading on `version`. On an unsupported version it shows one
--- error and takes `config_dir` and its after/ directory off 'runtimepath', so their ftplugin,
--- ftdetect, and after/ files don't run either. Runs before anything else in init.lua, so it only
--- uses APIs that older Neovim versions have.
---@param version? vim.Version defaults to the running Neovim
---@param config_dir? string defaults to stdpath("config")
---@return boolean
function M.ensure_supported(version, config_dir)
    local status, message = M.status(version)
    if status ~= "unsupported" then
        return true
    end
    vim.notify(message, vim.log.levels.ERROR)
    local function key(path)
        return (vim.fn.resolve(vim.fs.normalize(path)):gsub("/$", ""))
    end
    local dir = key(config_dir or vim.fn.stdpath("config"))
    for _, path in ipairs(vim.opt.rtp:get()) do
        local entry = key(path)
        if entry == dir or entry == dir .. "/after" then
            vim.opt.rtp:remove(path)
        end
    end
    return false
end

--- Briefly highlights yanked text, and on 0.13 pasted text too.
---@param group integer|string augroup for the autocmd
function M.highlight_yank_and_put(group)
    vim.api.nvim_create_autocmd(has_013 and { "TextYankPost", "TextPutPost" } or "TextYankPost", {
        group = group,
        callback = function()
            if has_013 then
                vim.hl.hl_op()
            else
                vim.hl.on_yank()
            end
        end,
    })
end

return M
