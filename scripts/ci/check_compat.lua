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
