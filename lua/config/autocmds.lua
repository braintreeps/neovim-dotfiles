local Utils = require("config.utils")

-- Highlight on yank, and on paste in Neovim 0.13
Utils.compat.highlight_yank_and_put(vim.api.nvim_create_augroup("highlight_yank", { clear = true }))
