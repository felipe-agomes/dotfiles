local M = {}

local admrh = require("config.ftplugin-setup.java-admrh-setup")

local function is_jdt_resource(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr or 0)

	return name:match("^jdt://") ~= nil or name:match("%.class$") ~= nil
end

local function is_real_java_source(bufnr)
	local buf = bufnr or 0
	local name = vim.api.nvim_buf_get_name(buf)

	return name ~= ""
		and vim.startswith(name, "/")
		and vim.bo[buf].buftype == ""
		and not is_jdt_resource(buf)
end

local guard_group = vim.api.nvim_create_augroup("config_jdtls_buffer_guard", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
	group = guard_group,
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if not client or client.name ~= "jdtls" then
			return
		end

		local filetype = vim.bo[args.buf].filetype
		if filetype ~= "" and filetype ~= "java" and not is_jdt_resource(args.buf) then
			local buf = args.buf
			local client_id = client.id

			vim.schedule(function()
				if vim.api.nvim_buf_is_valid(buf) then
					vim.lsp.buf_detach_client(buf, client_id)
				end
			end)
		end
	end,
})

vim.api.nvim_create_autocmd("FileType", {
	group = guard_group,
	callback = function(args)
		if vim.bo[args.buf].filetype == "java" or is_jdt_resource(args.buf) then
			return
		end

		for _, client in ipairs(vim.lsp.get_clients({ name = "jdtls", bufnr = args.buf })) do
			vim.lsp.buf_detach_client(args.buf, client.id)
		end
	end,
})

local function mason_bundles(pattern)
	return vim.fn.glob(vim.fn.stdpath("data") .. "/mason/packages/" .. pattern, false, true)
end

local function java_test_bundles()
	local excluded = {
		"com.microsoft.java.test.runner-jar-with-dependencies.jar",
		"jacocoagent.jar",
	}

	local bundles = mason_bundles("java-test/extension/server/*.jar")

	return vim.tbl_filter(function(jar)
		local name = vim.fn.fnamemodify(jar, ":t")

		return not vim.tbl_contains(excluded, name) and not name:match("^org%.objectweb%.asm")
	end, bundles)
end

local dap_attach_name = "WildFly 20 (remote 8787)"

local function windows_host()
	local route = vim.fn.system({ "ip", "-4", "route", "show", "default" })

	return route:match("default via ([%d%.]+)") or "127.0.0.1"
end

function M.setup_dap()
	local dap = require("dap")
	local configurations = dap.configurations.java or {}

	for _, configuration in ipairs(configurations) do
		if configuration.name == dap_attach_name then
			return
		end
	end

	require("jdtls").setup_dap({ hotcodereplace = "auto" })

	if dap.providers and dap.providers.configs then
		dap.providers.configs["jdtls"] = nil
	end

	table.insert(configurations, {
		type = "java",
		request = "attach",
		name = dap_attach_name,
		hostName = windows_host(),
		port = 8787,
		projectName = admrh.project_name(),
		cwd = admrh.shadow_dir(),
	})

	dap.configurations.java = configurations
end

local BUILD_FILES = {
	"pom.xml",
	"build.gradle",
	"build.gradle.kts",
	"settings.gradle",
	"settings.gradle.kts",
}

local function has_build_file(dir)
	for _, file in ipairs(BUILD_FILES) do
		if vim.fn.filereadable(dir .. "/" .. file) == 1 then
			return true
		end
	end

	return false
end

local function is_repo_boundary(dir)
	return vim.fn.isdirectory(dir .. "/.git") == 1
		or vim.fn.isdirectory(dir .. "/.svn") == 1
		or vim.fn.isdirectory(dir .. "/.hg") == 1
		or vim.fn.isdirectory(dir .. "/.mvn") == 1
		or vim.fn.filereadable(dir .. "/mvnw") == 1
		or vim.fn.filereadable(dir .. "/gradlew") == 1
end

-- Em repositorio multi-modulo, vim.fs.root para no pom mais proximo.
-- Aqui subimos ate a fronteira do repo e usamos o build file mais externo.
local function project_root(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr or 0)
	if name == "" then
		return nil
	end

	local dir = vim.fn.fnamemodify(name, ":p:h")
	local outermost

	while dir and dir ~= "/" do
		local has_build = has_build_file(dir)
		if has_build then
			outermost = dir
		end

		if is_repo_boundary(dir) then
			return has_build and dir or outermost
		end

		local parent = vim.fn.fnamemodify(dir, ":h")
		if parent == dir then
			break
		end
		dir = parent
	end

	return outermost
end

function M.setup()
	if not is_real_java_source(0) then
		return
	end

	local root_dir = project_root(0) or vim.fn.getcwd()
	local workspace_key = vim.fn.fnamemodify(root_dir, ":t") .. "-" .. vim.fn.sha256(root_dir):sub(1, 8)
	local workspace_dir = vim.fn.stdpath("cache") .. "/jdtls-workspace/" .. workspace_key
	local test_bundles = java_test_bundles()
	local bundles = mason_bundles("java-debug-adapter/extension/server/com.microsoft.java.debug.plugin-*.jar")

	vim.list_extend(bundles, test_bundles)

	local admrh_config = admrh.config(0)

	local config = {
		name = "jdtls",
		cmd = { "jdtls", "-data", workspace_dir },
		root_dir = root_dir,
		init_options = {
			bundles = bundles,
		},
		on_attach = function(client, _)
			if client.server_capabilities then
				client.server_capabilities.semanticTokensProvider = nil
			end

			if admrh_config then
				admrh.on_attach(client)
				M.setup_dap()
			end

			if #test_bundles == 0 then
				return
			end

			vim.keymap.set("n", "<leader>djt", function()
				require("jdtls").test_nearest_method()
			end, { buffer = true, desc = "Debug: Java test method" })

			vim.keymap.set("n", "<leader>djc", function()
				require("jdtls").test_class()
			end, { buffer = true, desc = "Debug: Java test class" })
		end,
	}

	if admrh_config then
		config.root_dir = admrh_config.root_dir
		config.cmd = admrh_config.cmd
		config.settings = vim.tbl_deep_extend("force", config.settings or {}, admrh_config.settings or {})
		admrh.setup_command()
	end

	require("jdtls").start_or_attach(config, {
		dap = {
			hotcodereplace = "auto",
		},
	})
end

return M
