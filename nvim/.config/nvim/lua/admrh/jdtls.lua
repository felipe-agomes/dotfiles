local paths = require("admrh.paths")
local shadow = require("admrh.shadow")

local M = {}

local dap_name = "WildFly 20 (remote 8787)"
local base_config

local function executable(path)
	return vim.fn.executable(path) == 1
end

function M.launcher()
	local mason = paths.join(paths.mason, "jdtls", "bin", "jdtls")
	if executable(mason) then
		return mason
	end

	return "/opt/jdt-language-server/bin/jdtls"
end

function M.java_executable()
	for _, jdk in ipairs(paths.jdtls_jdks) do
		local java = paths.join(jdk, "bin", "java")
		if executable(java) then
			return java
		end
	end

	return nil
end

function M.debug_bundles()
	return vim.fn.glob(
		paths.join(paths.mason, "java-debug-adapter/extension/server/com.microsoft.java.debug.plugin-*.jar"),
		false,
		true
	)
end

local function cmd()
	local command = { M.launcher() }

	local java = M.java_executable()
	if java then
		vim.list_extend(command, { "--java-executable", java })
	end

	vim.list_extend(command, {
		"--jvm-arg=-Xmx1200m",
		"--jvm-arg=-XX:+UseParallelGC",
		"--jvm-arg=-XX:GCTimeRatio=4",
		"--jvm-arg=-XX:AdaptiveSizePolicyWeight=90",
		"--jvm-arg=-Dsun.zip.disableMemoryMapping=true",
		"-data",
		paths.data_dir,
	})

	return command
end

local function settings()
	return {
		java = {
			configuration = {
				updateBuildConfiguration = "disabled",
				runtimes = {
					{ name = "JavaSE-11", path = paths.jdk11, default = true },
				},
			},
			autobuild = { enabled = false },
			maxConcurrentBuilds = 1,
			edit = { validateAllOpenBuffersOnChanges = false },
			referencesCodeLens = { enabled = false },
			implementationsCodeLens = { enabled = false },
			signatureHelp = { enabled = true },
			inlayHints = { parameterNames = { enabled = "none" } },
			eclipse = { downloadSources = false },
			maven = { downloadSources = false },
			sharedIndexes = { enabled = "on" },
			symbols = { includeSourceMethodDeclarations = false },
			completion = {
				maxResults = 50,
				guessMethodArguments = "off",
			},
			compile = { nullAnalysis = { mode = "disabled" } },
			saveActions = { organizeImports = false },
			cleanup = { actionsOnSave = {} },
			errors = { incompleteClasspath = { severity = "ignore" } },
			jdt = {
				ls = {
					lombokSupport = { enabled = false },
					protobufSupport = { enabled = false },
					androidSupport = { enabled = false },
				},
			},
			import = {
				exclusions = { "**/bin/**", "**/.svn/**", "xcape/**" },
				gradle = { enabled = false },
				maven = { enabled = false },
			},
			project = { encoding = "ignore" },
		},
	}
end

local function capabilities()
	local ok, blink = pcall(require, "blink.cmp")
	if ok then
		return blink.get_lsp_capabilities()
	end

	return vim.lsp.protocol.make_client_capabilities()
end

local function windows_host()
	local route = vim.fn.system({ "ip", "-4", "route", "show", "default" })

	return route:match("default via ([%d%.]+)") or "127.0.0.1"
end

local function setup_dap()
	local dap = require("dap")
	local configurations = dap.configurations.java or {}

	for _, configuration in ipairs(configurations) do
		if configuration.name == dap_name then
			return
		end
	end

	if dap.providers and dap.providers.configs then
		dap.providers.configs["jdtls"] = nil
	end

	table.insert(configurations, {
		type = "java",
		request = "attach",
		name = dap_name,
		hostName = windows_host(),
		port = 8787,
		projectName = shadow.project_name,
		cwd = paths.shadow,
	})

	dap.configurations.java = configurations
end

local function errors_only(err, result, ctx)
	if result and result.diagnostics then
		result.diagnostics = vim.tbl_filter(function(diagnostic)
			return diagnostic.severity == vim.lsp.protocol.DiagnosticSeverity.Error
		end, result.diagnostics)
	end

	vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx)
end

local function on_attach(client)
	client.server_capabilities.semanticTokensProvider = nil

	setup_dap()
end

local function build()
	shadow.ensure()

	return {
		name = "jdtls",
		cmd = cmd(),
		root_dir = paths.shadow,
		capabilities = capabilities(),
		flags = { debounce_text_changes = 300 },
		exit_timeout = 5000,
		init_options = { bundles = M.debug_bundles() },
		settings = settings(),
		handlers = { ["textDocument/publishDiagnostics"] = errors_only },
		on_attach = on_attach,
	}
end

function M.start(buf)
	base_config = base_config or build()

	require("jdtls").start_or_attach(vim.deepcopy(base_config), {
		dap = { hotcodereplace = "auto" },
	}, { bufnr = buf })
end

function M.find_dap_configuration()
	local ok, dap = pcall(require, "dap")
	if not ok then
		return nil
	end

	for _, candidate in ipairs(dap.configurations.java or {}) do
		if candidate.name == dap_name then
			return candidate
		end
	end

	return nil
end

local function stop_clients()
	local clients = vim.lsp.get_clients({ name = "jdtls" })
	for _, client in ipairs(clients) do
		client:stop()
	end

	vim.wait(5000, function()
		return #vim.lsp.get_clients({ name = "jdtls" }) == 0
	end, 100)
end

local function java_buffers()
	return vim.tbl_filter(function(buf)
		return vim.api.nvim_buf_is_loaded(buf) and paths.is_java_source(vim.api.nvim_buf_get_name(buf))
	end, vim.api.nvim_list_bufs())
end

local function restart_buffers()
	for _, buf in ipairs(java_buffers()) do
		M.start(buf)
	end
end

function M.restart()
	stop_clients()
	restart_buffers()
	vim.notify("admrh: jdtls reiniciado")
end

function M.regenerate()
	stop_clients()
	vim.fn.delete(paths.data_dir, "rf")
	shadow.ensure(true)
	base_config = nil
	restart_buffers()
	vim.notify("admrh: workspace do jdtls regenerado (reindexando)")
end

function M.wipe_data()
	stop_clients()
	vim.fn.delete(paths.data_dir, "rf")
	restart_buffers()
	vim.notify("admrh: data dir do jdtls apagado (reindexando)")
end

function M.show_logs()
	vim.cmd.split(paths.join(paths.data_dir, ".metadata", ".log"))
end

return M
