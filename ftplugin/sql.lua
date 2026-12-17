vim.keymap.set("n", "gd", function()
    require("config.utils").sql.goto_definition()
end, { buf = 0, desc = "SQL: [g]o to [d]efinition (CREATE statement)" })
