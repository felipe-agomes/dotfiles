local paths = require("admrh.paths")

local M = {}

local function check_path(label, path, is_dir)
	local ok = is_dir and vim.fn.isdirectory(path) == 1 or vim.uv.fs_stat(path) ~= nil
	if ok then
		vim.health.ok(label .. ": " .. path)
	else
		vim.health.error(label .. " nao encontrado: " .. path)
	end
end

local function check_executable(name)
	if vim.fn.executable(name) == 1 then
		vim.health.ok(name .. ": " .. vim.fn.exepath(name))
	else
		vim.health.error(name .. " nao encontrado no PATH")
	end
end

local function memory_gb()
	for _, line in ipairs(vim.fn.readfile("/proc/meminfo", "", 1)) do
		local kb = tonumber(line:match("MemTotal:%s+(%d+)"))
		if kb then
			return kb / 1024 / 1024
		end
	end

	return nil
end

local function check_mirror()
	local status = require("admrh.mirror").status()
	if status.running then
		vim.health.info("espelho de busca sincronizando agora")
	end

	if status.ready then
		local age = os.time() - status.synced_at
		vim.health.ok(string.format("espelho de busca: %s (sincronizado ha %ds)", paths.mirror, age))
	else
		vim.health.warn("espelho de busca ainda nao sincronizado", { "Rode :AdmrhMirrorSync" })
	end
end

local function check_jdtls()
	local jdtls = require("admrh.jdtls")
	local launcher = jdtls.launcher()

	if vim.fn.executable(launcher) == 1 then
		vim.health.ok("jdtls: " .. launcher)
	else
		vim.health.error("jdtls nao encontrado", { ":MasonInstall jdtls" })
	end

	if jdtls.java_executable() then
		vim.health.ok("Java 25 (runtime do jdtls): " .. jdtls.java_executable())
	else
		vim.health.warn("Java 25 nao encontrado; o jdtls usara o java do PATH")
	end

	check_path("JDK 11 (runtime do projeto)", paths.join(paths.jdk11, "bin", "java"))

	if #jdtls.debug_bundles() > 0 then
		vim.health.ok("java-debug-adapter instalado")
	else
		vim.health.warn(
			"java-debug-adapter ausente; o attach no WildFly nao funciona",
			{ ":MasonInstall java-debug-adapter" }
		)
	end

	check_path("shadow .classpath", paths.join(paths.shadow, ".classpath"))

	local clients = vim.lsp.get_clients({ name = "jdtls" })
	if #clients > 1 then
		vim.health.error(#clients .. " clientes jdtls ativos; esperado no maximo 1")
	else
		vim.health.ok(#clients .. " cliente jdtls ativo")
	end
end

function M.check()
	vim.health.start("ADMRH: workspace")
	check_path("workspace", paths.workspace, true)
	check_path("WildFly", paths.server, true)
	check_path("runner de testes", paths.join(paths.tests, "run-tests.sh"))

	vim.health.start("ADMRH: ferramentas")
	for _, name in ipairs({ "rg", "rsync", "nice", "ionice", "fzf" }) do
		check_executable(name)
	end

	vim.health.start("ADMRH: jdtls")
	check_jdtls()

	vim.health.start("ADMRH: busca")
	check_mirror()

	vim.health.start("ADMRH: WSL")
	local memory = memory_gb()
	if memory and memory < 6 then
		vim.health.warn(string.format("WSL com %.1f GB de RAM; o jdtls fica apertado", memory), {
			"Crie C:\\Users\\<usuario>\\.wslconfig com [wsl2] memory=6GB e rode wsl --shutdown",
		})
	elseif memory then
		vim.health.ok(string.format("WSL com %.1f GB de RAM", memory))
	end
end

return M
