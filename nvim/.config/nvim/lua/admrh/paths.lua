local M = {}

local data = vim.fn.stdpath("data")
local cache = vim.fn.stdpath("cache")

M.workspace = vim.env.ADMRH_ROOT or "/mnt/c/eclipse_workspace"
M.server = vim.env.ADMRH_SERVER or "/mnt/c/servers/wildfly-20.0.1.Final_adm"
M.tests = vim.env.ADMRH_TESTS or vim.fn.expand("~/dev/admrh-tests")

M.shadow = cache .. "/jdtls-shadow/admrh-workspace"
M.data_dir = cache .. "/jdtls-workspace/admrh-mason"
M.vendor = data .. "/jdtls-vendor/admrh-workspace"
M.classpath_mirror = data .. "/jdtls-vendor/admrh-workspace-classpath"
M.mirror = cache .. "/admrh/mirror"
M.backup = vim.fn.stdpath("state") .. "/backup"
M.mason = data .. "/mason/packages"

M.jdk11 = vim.env.ADMRH_JDK or vim.fn.expand("~/.local/share/jdks/temurin-11")
M.jdtls_jdks = {
	"/usr/lib/jvm/jdk-25.0.5.0.2-oracle-x64",
	vim.fn.expand("~/.sdkman/candidates/java/25.0.0.0-oracle"),
}

M.java_sources = {
	"rhsysweb/src",
	"rhsysejb/ejbModule",
	"rhsysutil/src",
}

local prefix = M.workspace .. "/"

function M.join(...)
	return table.concat({ ... }, "/")
end

function M.contains(path)
	return path ~= nil and vim.startswith(path, prefix)
end

function M.relative(path)
	if not M.contains(path) then
		return nil
	end

	return path:sub(#prefix + 1)
end

function M.is_java_source(path)
	local relative = M.relative(path)
	if not relative or not relative:match("%.java$") then
		return false
	end

	for _, source in ipairs(M.java_sources) do
		if vim.startswith(relative, source .. "/") then
			return true
		end
	end

	return false
end

function M.cwd_inside()
	local cwd = vim.uv.cwd() or ""

	return cwd == M.workspace or M.contains(cwd)
end

return M
