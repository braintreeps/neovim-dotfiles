local Utils = require("config.utils")

--- Returns the java binary of the mise-managed JDK `version`, or nil when mise has none.
---@return string?
local function java_executable(version)
    local home = Utils.lsp.java_home({ version })
    return home and (home .. "/bin/java")
end

--- Returns the java that jdtls uses without `--java-executable` ($JAVA_HOME, else PATH) and its
--- major version, or nil when there is none.
local function default_java()
    local java = vim.env.JAVA_HOME and vim.env.JAVA_HOME ~= "" and (vim.env.JAVA_HOME .. "/bin/java") or "java"
    if vim.fn.executable(java) == 0 then
        return nil
    end
    local ok, result = pcall(function()
        return vim.system({ java, "-version" }, { text = true }):wait()
    end)
    if not ok or result.code ~= 0 then
        return nil
    end
    -- `java -version` prints e.g. `openjdk version "25.0.1"` (or "1.8.0_x" for Java 8) on stderr.
    return java, tonumber(((result.stderr or "") .. (result.stdout or "")):match('version "(%d+)'))
end

-- jdtls 1.62.0 moved to Eclipse platform bundles that require Java 25 (org.eclipse.core.filesystem
-- and others); earlier releases run on Java 21. Mason only offers the latest jdtls, but it never
-- upgrades an existing install, so check the installed version.
---@return boolean? needs_25 nil when the version can't be read
local function jdtls_needs_java_25(jdtls_dir)
    local core = vim.fn.glob(jdtls_dir .. "plugins/org.eclipse.jdt.ls.core_*.jar", false, true)[1]
    local major, minor = (core or ""):match("org%.eclipse%.jdt%.ls%.core_(%d+)%.(%d+)%.")
    if not major then
        return nil
    end
    major, minor = tonumber(major), tonumber(minor)
    return major > 1 or (major == 1 and minor >= 62)
end

--- Picks the JDK that runs the jdtls server.
---@return boolean ok false when the installed jdtls needs JDK 25 and none was found
---@return string? java value for `--java-executable`; nil means jdtls uses the default java
local function server_java(jdtls_dir)
    local needs_25 = jdtls_needs_java_25(jdtls_dir)
    if needs_25 ~= false then
        local java_25 = java_executable("25")
        if java_25 then
            return true, java_25
        end
        local java, major = default_java()
        if java and major and major >= 25 then
            return true, java
        end
        if needs_25 then
            return false
        end
    end
    -- Older (or unidentified) jdtls: JDK 21 from mise when present, otherwise the default java.
    return true, java_executable("21")
end

local notified = {}

local function notify_once(key, message, level)
    if notified[key] then
        return
    end
    notified[key] = true
    vim.schedule(function()
        vim.notify(message, level, { title = "jdtls" })
    end)
end

--- Retries the Mason install when jdtls is missing and not already installing, so a failed
--- download is not stuck for the rest of the session.
local function ensure_jdtls_installing()
    local ok, mr = pcall(require, "mason-registry")
    if not ok then
        return
    end
    local found, pkg = pcall(mr.get_package, "jdtls")
    if found and (pkg:is_installed() or pkg:is_installing()) then
        return
    end
    -- Only say jdtls is installing once the install has started: refreshing the registry can fail.
    -- filetype_tooling's java entry installs jdtls too, so its install may be the one that started.
    Utils.mason.install_tools({ "jdtls" }, function()
        local has, jdtls_pkg = pcall(mr.get_package, "jdtls")
        if has and jdtls_pkg:is_installing() then
            notify_once(
                "installing",
                "Installing jdtls through Mason. Java language features start when it finishes.",
                vim.log.levels.INFO
            )
        elseif not (has and jdtls_pkg:is_installed()) then
            vim.schedule(function()
                vim.notify(
                    "Could not start installing jdtls: Mason's registry could not be refreshed or has no"
                        .. " jdtls package. Run `:MasonUpdate` to see the error, then reopen a Java file.",
                    vim.log.levels.ERROR,
                    { title = "jdtls" }
                )
            end)
        end
    end)
end

local jdtls = {
    "mfussenegger/nvim-jdtls",
    ft = "java",
    config = function()
        ---@param ev { buf: integer }
        local function setup_jdtls(ev)
            local bufnr = ev.buf
            local jdtls_dir = vim.fn.stdpath("data") .. "/mason/packages/jdtls/"
            if vim.fn.executable(jdtls_dir .. "bin/jdtls") == 0 then
                -- The Mason success hook re-fires FileType for this buffer once jdtls is installed.
                return ensure_jdtls_installing()
            end

            local ok, java = server_java(jdtls_dir)
            if not ok then
                return notify_once(
                    "java25",
                    "jdtls needs JDK 25 to run, and none was found through mise, $JAVA_HOME or PATH.\n"
                        .. "Install it with `mise install java@25` and reopen the file.\n"
                        .. "Projects can still target older Java versions.",
                    vim.log.levels.WARN
                )
            end
            notified.java25 = nil

            local jvmArg = "-javaagent:" .. jdtls_dir .. "lombok.jar"
            local cmd = { jdtls_dir .. "bin/jdtls", "--jvm-arg=" .. jvmArg }
            if java then
                table.insert(cmd, 2, "--java-executable=" .. java)
            end

            local runtimes = {}
            for _, version in ipairs({ "11", "17", "21", "25" }) do
                -- jdtls wants the JDK home, not its java binary.
                local home = Utils.lsp.java_home({ version })
                if home then
                    table.insert(runtimes, { name = "JavaSE-" .. version, path = home })
                end
            end

            local config = {
                cmd = cmd,
                root_dir = vim.fs.root(bufnr, { { "gradlew", "mvnw" }, ".git" }),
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
                        configuration = {
                            runtimes = runtimes,
                        },
                    },
                },
            }

            require("jdtls").start_or_attach(config, nil, { bufnr = bufnr })
        end

        vim.api.nvim_create_autocmd("FileType", {
            pattern = "java",
            callback = setup_jdtls,
        })

        local ok, mr = pcall(require, "mason-registry")
        if ok then
            mr:on("package:install:failed", function(pkg)
                if pkg.name == "jdtls" then
                    notified.installing = nil
                    vim.schedule(function()
                        vim.notify(
                            "jdtls failed to install through Mason. Reopen a Java file to retry,"
                                .. " or run `:MasonInstall jdtls` to see the error.",
                            vim.log.levels.ERROR,
                            { title = "jdtls" }
                        )
                    end)
                end
            end)
        end
    end,
}

return {
    jdtls,
    {
        "neovim/nvim-lspconfig",
        -- jdtls is started above, not through filetype_tooling, so declare it here: Java buffers
        -- then get LSP keymaps that explain when jdtls isn't attached.
        opts = { external_servers = { java = { "jdtls" } } },
    },
}
