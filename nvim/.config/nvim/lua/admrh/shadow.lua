local paths = require("admrh.paths")

local M = {}

M.project_name = "admrh-workspace"

local source_links = {
	{ name = "rhsysweb-src", path = "rhsysweb/src" },
	{ name = "rhsysejb-src", path = "rhsysejb/ejbModule" },
	{ name = "rhsysutil-src", path = "rhsysutil/src" },
}

local jar_globs = {
	"rhsysinstall/wildfly20/**/*.jar",
	"rhsysinstall/lib/**/*.jar",
	"rhsysinstall/lib-jasper/**/*.jar",
	"rhsysinstall/wildfly81/modules/com/**/*.jar",
	"rhsysinstall/wildfly81/modules/oracle/**/*.jar",
	"rhsysinstall/wildfly81/modules/org/**/*.jar",
	"rhsysinstall/lib-opensaml3/**/*.jar",
	"rhsysweb/WebContent/WEB-INF/lib/**/*.jar",
}

local m2_adm = vim.fn.expand("~/.m2/repository/com/adm")

local vendor_jars = {
	{ name = "activation-1.1.1.jar", source = m2_adm .. "/activation/1.0/activation-1.0.jar" },
	{ name = "jboss-ejb3-ext-api-2.1.0.jar", source = m2_adm .. "/jboss-ejb3-ext/2.1.0/jboss-ejb3-ext-2.1.0.jar" },
	{ name = "picketbox-4.0.21.Beta1.jar", source = m2_adm .. "/picketbox/4.0.21/picketbox-4.0.21.jar" },
	{ name = "resteasy-multipart-provider-3.0.8.Final.jar" },
	{ name = "resteasy-jaxrs-3.0.8.Final.jar" },
}

local function exists(path)
	return vim.uv.fs_stat(path) ~= nil
end

local function xml_escape(value)
	return (value:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function write_if_changed(path, content)
	if exists(path) and table.concat(vim.fn.readfile(path), "\n") == content then
		return
	end

	vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
	vim.fn.writefile(vim.split(content, "\n", { plain = true }), path)
end

local function ensure_vendor()
	vim.fn.mkdir(paths.vendor, "p")

	local missing = {}
	for _, jar in ipairs(vendor_jars) do
		local target = paths.join(paths.vendor, jar.name)
		if not exists(target) and jar.source and exists(jar.source) then
			vim.uv.fs_copyfile(jar.source, target)
		end
		if not exists(target) then
			missing[#missing + 1] = jar.name
		end
	end

	if #missing > 0 then
		vim.notify("admrh: jars ausentes no vendor: " .. table.concat(missing, ", "), vim.log.levels.WARN)
	end
end

local function mirror_jar(jar)
	local target = paths.join(paths.classpath_mirror, paths.relative(jar))
	local source_stat = vim.uv.fs_stat(jar)
	if not source_stat then
		return jar
	end

	local target_stat = vim.uv.fs_stat(target)
	if target_stat and target_stat.size == source_stat.size and target_stat.mtime.sec >= source_stat.mtime.sec then
		return target
	end

	vim.fn.mkdir(vim.fn.fnamemodify(target, ":h"), "p")
	if vim.uv.fs_copyfile(jar, target) then
		return target
	end

	return jar
end

local function project_xml()
	local lines = {
		'<?xml version="1.0" encoding="UTF-8"?>',
		"<projectDescription>",
		"  <name>" .. M.project_name .. "</name>",
		"  <comment></comment>",
		"  <projects></projects>",
		"  <buildSpec>",
		"    <buildCommand>",
		"      <name>org.eclipse.jdt.core.javabuilder</name>",
		"      <arguments></arguments>",
		"    </buildCommand>",
		"  </buildSpec>",
		"  <natures>",
		"    <nature>org.eclipse.jdt.core.javanature</nature>",
		"  </natures>",
		"  <linkedResources>",
	}

	for _, link in ipairs(source_links) do
		local source = paths.join(paths.workspace, link.path)
		if exists(source) then
			vim.list_extend(lines, {
				"    <link>",
				"      <name>" .. link.name .. "</name>",
				"      <type>2</type>",
				"      <locationURI>" .. xml_escape("file:" .. source) .. "</locationURI>",
				"    </link>",
			})
		end
	end

	vim.list_extend(lines, { "  </linkedResources>", "</projectDescription>" })

	return table.concat(lines, "\n") .. "\n"
end

local function classpath_xml()
	local lines = {
		'<?xml version="1.0" encoding="UTF-8"?>',
		"<classpath>",
	}

	for _, link in ipairs(source_links) do
		if exists(paths.join(paths.workspace, link.path)) then
			table.insert(lines, '  <classpathentry kind="src" path="' .. link.name .. '"/>')
		end
	end

	table.insert(
		lines,
		'  <classpathentry kind="con" path="org.eclipse.jdt.launching.JRE_CONTAINER/org.eclipse.jdt.internal.debug.ui.launcher.StandardVMType/JavaSE-11"/>'
	)

	local seen = {}
	for _, pattern in ipairs(jar_globs) do
		local jars = vim.fn.glob(paths.join(paths.workspace, pattern), false, true)
		table.sort(jars)
		for _, jar in ipairs(jars) do
			if not seen[jar] then
				seen[jar] = true
				table.insert(lines, '  <classpathentry kind="lib" path="' .. xml_escape(mirror_jar(jar)) .. '"/>')
			end
		end
	end

	for _, jar in ipairs(vendor_jars) do
		local path = paths.join(paths.vendor, jar.name)
		if exists(path) then
			table.insert(lines, '  <classpathentry kind="lib" path="' .. xml_escape(path) .. '"/>')
		end
	end

	vim.list_extend(lines, { '  <classpathentry kind="output" path="bin"/>', "</classpath>" })

	return table.concat(lines, "\n") .. "\n"
end

local ignored_problems = {
	"deprecation",
	"forbiddenReference",
	"discouragedReference",
	"missingSerialVersion",
	"rawTypeReference",
	"uncheckedTypeOperation",
	"unusedImport",
	"unusedLocal",
	"unusedPrivateMember",
	"unusedWarningToken",
	"unnecessaryTypeCheck",
	"redundantSuperinterface",
	"typeParameterHiding",
	"fieldHiding",
	"localVariableHiding",
	"potentialNullReference",
	"nullReference",
	"resourceLeak",
	"potentiallyUnclosedCloseable",
	"unlikelyCollectionMethodArgumentType",
	"unlikelyEqualsArgumentType",
	"deadCode",
	"indirectStaticAccess",
	"staticAccessReceiver",
	"unusedTypeParameter",
	"emptyStatement",
	"incompleteEnumSwitch",
	"missingEnumCaseDespiteDefault",
	"switchMissingDefaultCase",
}

local function jdt_prefs()
	local lines = {
		"eclipse.preferences.version=1",
		"org.eclipse.jdt.core.compiler.codegen.inlineJsrBytecode=enabled",
		"org.eclipse.jdt.core.compiler.codegen.targetPlatform=11",
		"org.eclipse.jdt.core.compiler.compliance=11",
		"org.eclipse.jdt.core.compiler.problem.assertIdentifier=error",
		"org.eclipse.jdt.core.compiler.problem.enablePreviewFeatures=disabled",
		"org.eclipse.jdt.core.compiler.problem.enumIdentifier=error",
		"org.eclipse.jdt.core.compiler.release=enabled",
		"org.eclipse.jdt.core.compiler.source=11",
	}

	for _, problem in ipairs(ignored_problems) do
		lines[#lines + 1] = "org.eclipse.jdt.core.compiler.problem." .. problem .. "=ignore"
	end

	return table.concat(lines, "\n") .. "\n"
end

local function resource_prefs()
	return table.concat({
		"eclipse.preferences.version=1",
		"encoding/" .. M.project_name .. "=ISO-8859-1",
	}, "\n") .. "\n"
end

function M.classpath_file()
	return paths.join(paths.shadow, ".classpath")
end

function M.ensure(force)
	local project = paths.join(paths.shadow, ".project")

	write_if_changed(paths.join(paths.shadow, ".settings", "org.eclipse.jdt.core.prefs"), jdt_prefs())
	write_if_changed(paths.join(paths.shadow, ".settings", "org.eclipse.core.resources.prefs"), resource_prefs())

	if not force and exists(project) and exists(M.classpath_file()) then
		return paths.shadow
	end

	ensure_vendor()
	write_if_changed(project, project_xml())
	write_if_changed(M.classpath_file(), classpath_xml())

	return paths.shadow
end

function M.jars()
	if vim.fn.filereadable(M.classpath_file()) == 0 then
		return nil
	end

	local jars = {}
	for _, line in ipairs(vim.fn.readfile(M.classpath_file())) do
		local kind = line:match('kind="(%a+)"')
		local target = line:match('path="([^"]+)"')
		if kind == "lib" and target then
			jars[#jars + 1] = target
		end
	end

	return jars
end

return M
