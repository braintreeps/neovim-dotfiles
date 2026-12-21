-- The Neovim versions this config supports, and the behavior that differs between them. Code
-- outside this module targets `minimum`; anything that needs a newer version goes here with a
-- fallback, so dropping a version means editing only this file.
local M = {}

M.minimum = "0.12"
M.latest_stable = "0.13"

---@param version vim.Version
---@return string
local function format(version)
    local text = ("%d.%d.%d"):format(version.major, version.minor, version.patch)
    if type(version.prerelease) == "string" then
        text = text .. "-" .. version.prerelease
    end
    return text
end

---@alias CompatStatus "unsupported"|"previous"|"latest"|"newer"|"development"

---@param version vim.Version
---@return boolean
local function before_latest(version)
    return vim.version.lt({ version.major, version.minor, 0 }, vim.version.parse(M.latest_stable))
end

---@param version vim.Version
---@return boolean
local function before_minimum(version)
    return vim.version.lt(
        { version.major, version.minor, 0 },
        vim.version.parse(M.minimum)
    )
end

--- Where `version` sits in the support window, with a message saying so. A prerelease sorts
--- before its release, but development builds on the minimum supported line remain supported.
---@param version? vim.Version defaults to the running Neovim
---@return CompatStatus status
---@return string message
function M.status(version)
    version = version or vim.version()
    local text = format(version)
    local latest = vim.version.parse(M.latest_stable)
    if before_minimum(version) then
        return "unsupported", ("Neovim %s is not supported. This config needs %s or newer."):format(text, M.minimum)
    elseif version.prerelease then
        return "development",
            ("Neovim %s is a development build. Only releases are supported; nightly is tested, but its failures don't block merges."):format(
                text
            )
    elseif before_latest(version) then
        return "previous",
            ("Neovim %s is the previous stable release. Support ends when the next stable release ships, so upgrade to %s."):format(
                text,
                M.latest_stable
            )
    elseif vim.version.gt({ version.major, version.minor, 0 }, latest) then
        return "newer",
            ("Neovim %s is newer than %s, the latest release this config is tested on. Report anything that breaks."):format(
                text,
                M.latest_stable
            )
    end
    return "latest", ("Neovim %s is the latest stable release."):format(text)
end

--- Behavior that differs between supported versions, described for someone running `version`.
---@param version? vim.Version defaults to the running Neovim
---@return string[]
function M.notes(version)
    version = version or vim.version()
    if M.status(version) == "unsupported" then
        return {}
    elseif before_latest(version) then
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

--- Briefly highlights yanked text, and pasted text too where Neovim has TextPutPost and
--- vim.hl.hl_op() (0.13). Checks for both rather than the version, because early 0.13
--- development builds have neither.
---@param group integer|string augroup for the autocmd
function M.highlight_yank_and_put(group)
    local has_put = vim.hl.hl_op ~= nil and vim.fn.exists("##TextPutPost") == 1
    vim.api.nvim_create_autocmd(has_put and { "TextYankPost", "TextPutPost" } or "TextYankPost", {
        group = group,
        callback = function()
            if has_put then
                vim.hl.hl_op()
            else
                vim.hl.on_yank()
            end
        end,
    })
end

return M
