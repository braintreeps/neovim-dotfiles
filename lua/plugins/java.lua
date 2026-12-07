local java_executables = {}

local function java_executable(version)
    if java_executables[version] == nil then
        local ok, result = pcall(function()
            return vim.system({ "mise", "where", "java@" .. version }, { text = true }):wait()
        end)
        local home = ok and result.code == 0 and vim.trim(result.stdout) or ""
        java_executables[version] = home ~= "" and (home .. "/bin/java") or false
    end
    return java_executables[version] or nil
end

-- jdtls 1.62.0 moved to Eclipse platform bundles that require Java 25 (org.eclipse.core.filesystem
-- and others); earlier releases run on Java 21. Mason only offers the latest jdtls, but it never
-- upgrades an existing install, so check the installed version.
local function jdtls_needs_java_25(jdtls_dir)
    local core = vim.fn.glob(jdtls_dir .. "plugins/org.eclipse.jdt.ls.core_*.jar", false, true)[1]
    local major, minor = (core or ""):match("org%.eclipse%.jdt%.ls%.core_(%d+)%.(%d+)%.")
    if not major then
        return true -- unknown layout: assume a current release
    end
    major, minor = tonumber(major), tonumber(minor)
    return major > 1 or (major == 1 and minor >= 62)
end

return {
    "mfussenegger/nvim-jdtls",
    ft = "java",
    config = function()
        local function setup_jdtls()
            local jdtls_dir = vim.fn.stdpath("data") .. "/mason/packages/jdtls/"
            if vim.fn.executable(jdtls_dir .. "bin/jdtls") == 0 then
                return
            end
            local jvmArg = "-javaagent:" .. jdtls_dir .. "lombok.jar"
            local cmd = { jdtls_dir .. "bin/jdtls", "--jvm-arg=" .. jvmArg }

            if jdtls_needs_java_25(jdtls_dir) then
                local server_java = java_executable("25")
                if not server_java then
                    vim.schedule(function()
                        vim.notify(
                            "jdtls needs JDK 25 to run, and none was found through mise.\n"
                                .. "Install it with `mise install java@25` and reopen the file.\n"
                                .. "Projects can still target older Java versions.",
                            vim.log.levels.WARN,
                            { title = "jdtls" }
                        )
                    end)
                    return
                end
                table.insert(cmd, 2, "--java-executable=" .. server_java)
            else
                -- Older installs keep running on JDK 21 (or the default java), so they don't need JDK 25.
                local java_21_path = java_executable("21")
                if java_21_path then
                    table.insert(cmd, 2, "--java-executable=" .. java_21_path)
                end
            end

            local runtimes = {}
            for _, version in ipairs({ "11", "17", "21", "25" }) do
                local path = java_executable(version)
                if path then
                    table.insert(runtimes, { name = "JavaSE-" .. version, path = path })
                end
            end

            local config = {
                cmd = cmd,
                root_dir = vim.fs.root(0, { "gradlew", ".git", "mvnw" }),
                settings = {
                    java = {
                        completion = {
                            favoriteStaticMembers = {
                                "org.junit.Assert.*",
                                "org.mockito.Mockito.*",
                                "org.mockito.ArgumentMatchers.*",
                            },
                        },
                        referencesCodeLens = {
                            enabled = true,
                        },
                    },
                    configuration = {
                        runtimes = runtimes,
                    },
                },
            }

            require("jdtls").start_or_attach(config)
        end

        vim.api.nvim_create_autocmd("FileType", {
            pattern = "java",
            callback = setup_jdtls,
        })
    end,
}
