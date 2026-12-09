-- Regenerates CHEATSHEET.md in the repo root with the cheatsheet_generator.nvim install under stdpath("data").
-- Run from the repo root: nvim --headless -l scripts/ci/cheatsheet.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local plugin_dir = vim.fn.stdpath("data") .. "/lazy/cheatsheet_generator.nvim"
if vim.fn.isdirectory(plugin_dir) == 0 then
    error("cheatsheet_generator.nvim is not installed at " .. plugin_dir)
end
vim.opt.rtp:prepend(plugin_dir)
vim.fn.chdir(root)

local generator = require("cheatsheet_generator")
local spec = dofile(root .. "/lua/plugins/cheatsheet_generator.lua")[1]
generator.setup(spec.opts)

local path = root .. "/CHEATSHEET.md"
vim.fn.delete(path)

-- Runs the external script directly: generator.generate() hard-codes ~/.config/nvim as the working directory.
local result = vim.system({
    vim.v.progpath,
    "--clean",
    "--headless",
    "-c",
    "set rtp+=.",
    "-l",
    plugin_dir .. "/lua/cheatsheet_generator/external_script.lua",
    vim.json.encode(generator.get_config()),
}, { cwd = root, text = true }):wait()
-- external_script.lua exits non-zero on errors since cheatsheet_generator v1.0.0; the output checks also catch older versions.
if result.code ~= 0 or result.stdout:find("Error:", 1, true) or vim.fn.filereadable(path) == 0 then
    error("cheatsheet generation failed:\n" .. result.stdout .. result.stderr)
end

-- The generator writes no final newline; a readfile/writefile round trip adds one, as .editorconfig expects.
vim.fn.writefile(vim.fn.readfile(path), path)
print("Regenerated " .. path)
