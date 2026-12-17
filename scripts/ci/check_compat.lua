-- Checks config.utils.compat: where Neovim versions sit in the support window, the notes about
-- behavior that differs between supported versions, and the version-specific yank highlight.
-- Run from the repo root: nvim --clean --headless -l scripts/ci/check_compat.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root)

local compat = require("config.utils.compat")

local failures = {}
local function check(cond, msg)
    if not cond then
        failures[#failures + 1] = msg
    end
end

local function status(version)
    return compat.status(vim.version.parse(version))
end

check(status("0.11.7") == "unsupported", "0.11 is unsupported")
check(status("0.12.0") == "previous", "0.12.0 is the previous stable")
check(status("0.12.7") == "previous", "0.12.7 is the previous stable")
check(status("0.13.0") == "latest", "0.13.0 is the latest stable")
check(status("0.13.2") == "latest", "a 0.13 patch release is the latest stable")
check(status("0.14.0-dev") == "development", "0.14 nightly is a development build")
check(status("0.13.0-dev") == "development", "a 0.13 prerelease is a development build, not a stable release")
check(status("0.13.1-dev") == "development", "a build between 0.13 releases is a development build")
check(status("0.12.0-dev") == "unsupported", "a 0.12 prerelease predates 0.12.0, so it is unsupported")
check(status("0.14.0") == "newer", "a stable release after latest_stable is newer than the window")
local _, newer_message = status("0.14.0")
check(newer_message:find(compat.latest_stable, 1, true), "the newer message names the latest tested release")

local _, message = status("0.11.7")
check(
    message:find("0.11.7", 1, true) and message:find(compat.minimum, 1, true),
    "unsupported message names both versions"
)
check(compat.status() ~= "unsupported", "the Neovim running this check is supported")

local function notes(version)
    return table.concat(compat.notes(vim.version.parse(version)), "\n")
end
check(notes("0.11.7") == "", "no notes for an unsupported version")
check(notes("0.12.7"):find("Q", 1, true), "0.12 notes the Q change in 0.13")
check(notes("0.13.0"):find("Q", 1, true), "0.13 notes the Q change from 0.12")
check(notes("0.14.0"):find("Q adds cursors", 1, true), "a newer release gets the 0.13 Q note")
check(notes("0.13.0-dev"):find("Q adds cursors", 1, true), "a 0.13 development build gets the 0.13 Q note")

-- An unsupported Neovim stops the config with one error, and takes the config directory off
-- 'runtimepath' so its ftplugin and after/ files don't run either
local config_dir = vim.fs.normalize(vim.fn.tempname())
vim.fn.mkdir(config_dir .. "/ftplugin", "p")
vim.fn.writefile({ "vim.g.check_compat_ftplugin_ran = true" }, config_dir .. "/ftplugin/check_compat.lua")
vim.opt.rtp:prepend(config_dir)
vim.opt.rtp:append(config_dir .. "/after")
local function ftplugin_runs()
    vim.g.check_compat_ftplugin_ran = nil
    vim.api.nvim_buf_call(vim.api.nvim_create_buf(true, false), function()
        vim.bo.filetype = "check_compat"
    end)
    return vim.g.check_compat_ftplugin_ran == true
end
local errors = {}
local notify = vim.notify
vim.notify = function(msg, level)
    if level == vim.log.levels.ERROR then
        errors[#errors + 1] = msg
    end
end
check(compat.ensure_supported(vim.version.parse("0.12.7"), config_dir) == true, "a supported version keeps loading")
check(ftplugin_runs(), "a supported version keeps the config's ftplugins")
check(compat.ensure_supported(vim.version.parse("0.11.7"), config_dir) == false, "an unsupported version stops")
vim.notify = notify
check(#errors == 1 and errors[1]:find("0.11.7", 1, true), "an unsupported version shows one error")
local rtp = vim.opt.rtp:get()
check(
    not vim.tbl_contains(rtp, config_dir) and not vim.tbl_contains(rtp, config_dir .. "/after"),
    "an unsupported version takes the config directory off 'runtimepath'"
)
check(not ftplugin_runs(), "an unsupported version doesn't run the config's ftplugins")
vim.fn.delete(config_dir, "rf")

-- Yanks are highlighted on every supported version, pastes only from 0.13
local group = vim.api.nvim_create_augroup("check_compat", { clear = true })
compat.highlight_yank_and_put(group)
local events = {}
for _, autocmd in ipairs(vim.api.nvim_get_autocmds({ group = group })) do
    events[autocmd.event] = true
end
check(events.TextYankPost, "yanks are highlighted")
if vim.fn.has("nvim-0.13") == 1 then
    check(events.TextPutPost, "pastes are highlighted on 0.13")
else
    check(not events.TextPutPost, "pastes are not highlighted before 0.13")
end

if #failures > 0 then
    io.stderr:write("config.utils.compat checks failed:\n" .. table.concat(failures, "\n") .. "\n")
    os.exit(1)
end
print("config.utils.compat checks pass")
