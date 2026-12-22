local M = {}

local root = vim.env.ADMRH_ROOT or "/mnt/c/eclipse_workspace"
local server = vim.env.ADMRH_SERVER or "/mnt/c/servers/wildfly-20.0.1.Final_adm"

local projects = {
	{ name = "rhsysutil", src = "rhsysutil/src", out = "rhsysutil" },
	{ name = "rhsysejb", src = "rhsysejb/ejbModule", out = "rhsysejb" },
	{ name = "rhsysweb", src = "rhsysweb/src", out = "rhsysweb" },
}

local javac_candidates = {
	"/usr/lib/jvm/java-21-openjdk-amd64/bin/javac",
	vim.fn.expand("~/.sdkman/candidates/java/21.0.2-graal/bin/javac"),
	vim.fn.expand("~/.sdkman/candidates/java/current/bin/javac"),
	vim.fn.exepath("javac"),
}

local function path_join(...)
	return table.concat({ ... }, "/")
end

local function notify(message, level)
	vim.notify("admrh: " .. message, level or vim.log.levels.INFO)
end

local function find_javac()
	for _, candidate in ipairs(javac_candidates) do
		if candidate ~= "" and vim.fn.executable(candidate) == 1 then
			return candidate
		end
	end

	return nil
end

function M.staging()
	return path_join(vim.fn.stdpath("cache"), "admrh-deploy")
end

function M.classes_dir()
	return path_join(M.staging(), "classes")
end

function M.sources_dir()
	return path_join(M.staging(), "src")
end

function M.ear_dir()
	return path_join(M.staging(), "rhsys.ear")
end

function M.deployment_dir()
	return path_join(server, "standalone", "deployments", "rhsys.ear")
end

local function project_source(project)
	return path_join(root, project.src)
end

local function project_output(project)
	return path_join(M.classes_dir(), project.out)
end

local function project_mirror(project)
	return path_join(M.sources_dir(), project.out)
end

local function shadow_classpath()
	local ok, admrh = pcall(require, "config.ftplugin-setup.java-admrh-setup")
	if not ok then
		return nil
	end

	local classpath_file = path_join(admrh.shadow_dir(), ".classpath")
	if vim.fn.filereadable(classpath_file) == 0 then
		notify("shadow sem .classpath; abra um buffer Java para gerar", vim.log.levels.ERROR)
		return nil
	end

	local jars = {}
	for _, line in ipairs(vim.fn.readfile(classpath_file)) do
		local kind = line:match('kind="(%a+)"')
		local target = line:match('path="([^"]+)"')
		if kind == "lib" and target then
			jars[#jars + 1] = target
		end
	end

	return jars
end

local function class_file(project, source)
	local base = project_mirror(project)
	local relative = source:sub(#base + 2, -6)

	return path_join(project_output(project), relative .. ".class")
end

local function is_stale(project, source)
	local compiled = vim.uv.fs_stat(class_file(project, source))
	if not compiled then
		return true
	end

	local original = vim.uv.fs_stat(source)

	return original ~= nil and original.mtime.sec > compiled.mtime.sec
end

local function parse_diagnostics(result)
	local items = {}
	for _, line in ipairs(vim.split(result.stderr or "", "\n")) do
		local file, lnum, kind, message = line:match("^(.-):(%d+): (%a+): (.*)$")
		if file then
			items[#items + 1] = {
				filename = file,
				lnum = tonumber(lnum),
				type = kind == "error" and "E" or "W",
				text = message,
			}
		end
	end

	return items
end

local function run(cmd, callback)
	return vim.system(cmd, { cwd = root, text = true }, function(result)
		vim.schedule(function()
			callback(result)
		end)
	end)
end

local function sync_sources(project, callback)
	local mirror = project_mirror(project)
	vim.fn.mkdir(mirror, "p")

	run({
		"rsync",
		"-a",
		"--delete",
		"--exclude=*.class",
		project_source(project) .. "/",
		mirror .. "/",
	}, function(result)
		if result.code ~= 0 then
			notify("falha ao espelhar as fontes de " .. project.name, vim.log.levels.ERROR)
			callback(false)
			return
		end

		callback(true)
	end)
end

local function map_diagnostics(project, items)
	local mirror = project_mirror(project) .. "/"
	local source = project_source(project) .. "/"

	for _, item in ipairs(items) do
		if item.filename and vim.startswith(item.filename, mirror) then
			item.filename = source .. item.filename:sub(#mirror + 1)
		end
	end

	return items
end

local function compile_project(project, javac, jars, full, callback)
	sync_sources(project, function(ok)
		if not ok then
			callback(true, {})
			return
		end

		local mirror = project_mirror(project)
		local sources = vim.fn.glob(path_join(mirror, "**/*.java"), false, true)
		local files = {}
		for _, source in ipairs(sources) do
			if full or is_stale(project, source) then
				files[#files + 1] = source
			end
		end

		if #files == 0 then
			notify("nada a compilar em " .. project.name)
			callback(nil, {})
			return
		end

		local output = project_output(project)
		vim.fn.mkdir(output, "p")

		local classpath = { output }
		for _, other in ipairs(projects) do
			classpath[#classpath + 1] = project_output(other)
		end
		vim.list_extend(classpath, jars)

		local args_file = path_join(M.staging(), project.out .. "-javac.args")
		vim.fn.writefile(files, args_file)

		local cmd = {
			javac,
			"--release",
			"11",
			"-encoding",
			"ISO-8859-1",
			"-g",
			"-nowarn",
			"-sourcepath",
			mirror,
			"-classpath",
			table.concat(classpath, ":"),
			"-d",
			output,
			"@" .. args_file,
		}

		notify(string.format("compilando %s (%d arquivos)", project.name, #files))

		run(cmd, function(result)
			local errors = map_diagnostics(project, parse_diagnostics(result))
			callback(result.code ~= 0 and result or nil, errors)
		end)
	end)
end

local function sync_resources(project, callback)
	vim.fn.mkdir(project_output(project), "p")

	run({
		"rsync",
		"-a",
		"--delete",
		"--exclude=*.java",
		"--exclude=*.class",
		project_mirror(project) .. "/",
		project_output(project) .. "/",
	}, function()
		callback()
	end)
end

local function compile_all(selected, javac, jars, full, index, errors, callback)
	if index > #selected then
		callback(#errors == 0, errors)
		return
	end

	local project = selected[index]
	compile_project(project, javac, jars, full, function(failure, project_errors)
		if failure then
			vim.list_extend(errors, project_errors)
			callback(false, errors)
			return
		end

		vim.list_extend(errors, project_errors)
		sync_resources(project, function()
			compile_all(selected, javac, jars, full, index + 1, errors, callback)
		end)
	end)
end

function M.compile(opts)
	opts = opts or {}

	if M._compiling then
		notify("compilacao em andamento", vim.log.levels.WARN)
		return
	end

	local javac = find_javac()
	if not javac then
		notify("javac nao encontrado", vim.log.levels.ERROR)
		return
	end

	local jars = shadow_classpath()
	if not jars then
		return
	end

	local selected = {}
	for _, project in ipairs(projects) do
		if not opts.only or project.out == opts.only then
			selected[#selected + 1] = project
		end
	end

	if #selected == 0 then
		notify("projeto invalido: " .. tostring(opts.only), vim.log.levels.ERROR)
		return
	end

	M._compiling = true
	vim.fn.mkdir(M.staging(), "p")

	compile_all(selected, javac, jars, opts.full == true, 1, {}, function(ok, errors)
		M._compiling = false
		vim.fn.setqflist(errors, "r")
		if ok then
			notify("compilacao concluida")
		else
			notify("compilacao falhou; veja o quickfix", vim.log.levels.ERROR)
		end

		if opts.on_done then
			opts.on_done(ok)
		end
	end)
end

local function output_of(name)
	return path_join(M.classes_dir(), name)
end

local function assemble_steps()
	local ear = M.ear_dir()

	return {
		{
			dest = path_join(ear, "META-INF"),
			source = path_join(root, "rhsys/EarContent/META-INF"),
		},
		{
			dest = path_join(ear, "rhsysweb.war"),
			source = path_join(root, "rhsysweb/WebContent"),
			extra = { "--exclude=/WEB-INF/classes" },
		},
		{
			dest = path_join(ear, "rhsysweb.war/WEB-INF/classes"),
			source = output_of("rhsysweb"),
		},
		{
			dest = path_join(ear, "rhsysweb.war/WEB-INF/classes"),
			source = path_join(root, "rhsysweb/WebContent/WEB-INF/classes"),
			delete = false,
		},
		{
			dest = path_join(ear, "rhsysejb.jar"),
			source = output_of("rhsysejb"),
		},
		{
			dest = path_join(ear, "lib/rhsysutil.jar"),
			source = output_of("rhsysutil"),
		},
	}
end

local function assemble_chain(steps, index, callback)
	if index > #steps then
		callback(true)
		return
	end

	local step = steps[index]
	vim.fn.mkdir(step.dest, "p")

	local cmd = { "rsync", "-a" }
	if step.delete ~= false then
		cmd[#cmd + 1] = "--delete"
	end
	for _, option in ipairs(step.extra or {}) do
		cmd[#cmd + 1] = option
	end
	cmd[#cmd + 1] = step.source .. "/"
	cmd[#cmd + 1] = step.dest .. "/"

	run(cmd, function(result)
		if result.code ~= 0 then
			notify("falha ao montar o ear: " .. (result.stderr or ""), vim.log.levels.ERROR)
			callback(false)
			return
		end

		assemble_chain(steps, index + 1, callback)
	end)
end

function M.assemble(callback)
	assemble_chain(assemble_steps(), 1, callback)
end

local function manifest(dir, callback)
	vim.system({ "find", ".", "-type", "f", "-printf", "%P\t%s\t%T@\n" }, { cwd = dir, text = true }, function(result)
		vim.schedule(function()
			local entries = {}
			for _, line in ipairs(vim.split(result.stdout or "", "\n")) do
				local path, size, mtime = line:match("^(.-)\t(%d+)\t([%d%.]+)$")
				if path then
					entries[path] = size .. ":" .. string.format("%d", tonumber(mtime) or 0)
				end
			end
			callback(entries)
		end)
	end)
end

function M.check()
	local target = M.deployment_dir()
	if vim.fn.isdirectory(target) == 0 then
		notify("deploy atual nao encontrado: " .. target, vim.log.levels.ERROR)
		return
	end

	local left, right
	local pending = 2

	local function finish()
		pending = pending - 1
		if pending > 0 then
			return
		end

		local items = {}
		local added, removed = 0, 0
		for path in pairs(left) do
			if not right[path] then
				added = added + 1
				items[#items + 1] = { text = "novo " .. path }
			end
		end
		for path in pairs(right) do
			if not left[path] then
				removed = removed + 1
				items[#items + 1] = { text = "remover " .. path }
			end
		end

		table.sort(items, function(a, b)
			return a.text < b.text
		end)
		vim.fn.setqflist(items, "r")
		notify(string.format("diff do deploy: %d novos, %d removidos", added, removed))
	end

	manifest(M.ear_dir(), function(entries)
		left = entries
		finish()
	end)
	manifest(target, function(entries)
		right = entries
		finish()
	end)
end

function M.publish(callback)
	local target = M.deployment_dir()
	if vim.fn.isdirectory(target) == 0 then
		notify("deploy atual nao encontrado: " .. target, vim.log.levels.ERROR)
		return
	end

	local left, right
	local pending = 2
	local started = vim.uv.hrtime()
	local staging = M.ear_dir()

	local function finish()
		pending = pending - 1
		if pending > 0 then
			return
		end

		local copies = {}
		local deletes = {}
		for path, stamp in pairs(left) do
			if right[path] ~= stamp then
				copies[#copies + 1] = path
			end
		end
		for path in pairs(right) do
			if not left[path] then
				deletes[#deletes + 1] = path
			end
		end

		if #copies == 0 and #deletes == 0 then
			notify("deploy ja sincronizado")
			if callback then
				callback(true)
			end
			return
		end

		local copy_list = path_join(M.staging(), "publish-copy.txt")
		vim.fn.writefile(copies, copy_list)

		run({ "rsync", "-a", "--files-from=" .. copy_list, staging .. "/", target .. "/" }, function(result)
			if result.code ~= 0 then
				notify("falha ao publicar: " .. (result.stderr or ""), vim.log.levels.ERROR)
				if callback then
					callback(false)
				end
				return
			end

			local function done()
				local elapsed = (vim.uv.hrtime() - started) / 1e9
				notify(string.format("publicado em %.1fs (%d copiados, %d removidos)", elapsed, #copies, #deletes))
				if callback then
					callback(true)
				end
			end

			if #deletes == 0 then
				done()
				return
			end

			local delete_list = path_join(M.staging(), "publish-delete.txt")
			vim.fn.writefile(deletes, delete_list)
			run({ "bash", "-c", 'cd "$1" && xargs -d "\n" -r rm -f < "$2"', "bash", target, delete_list }, function()
				done()
			end)
		end)
	end

	manifest(staging, function(entries)
		left = entries
		finish()
	end)
	manifest(target, function(entries)
		right = entries
		finish()
	end)
end

function M.start()
	local launcher = path_join(server, "bin", "standalone.bat")
	if vim.fn.filereadable(launcher) == 0 then
		notify("standalone.bat nao encontrado", vim.log.levels.ERROR)
		return
	end

	local windows_launcher = "C:\\servers\\wildfly-20.0.1.Final_adm\\bin\\standalone.bat"
	vim.fn.jobstart({ "cmd.exe", "/c", "start", "WildFly ADM", windows_launcher, "-b", "localhost" }, { detach = true })
	notify("subindo o WildFly")
end

function M.attach()
	local ok, dap = pcall(require, "dap")
	if not ok then
		notify("nvim-dap nao disponivel", vim.log.levels.ERROR)
		return
	end

	local configuration
	for _, candidate in ipairs(dap.configurations.java or {}) do
		if candidate.name == "WildFly 20 (remote 8787)" then
			configuration = candidate
		end
	end

	if not configuration then
		notify("abra um buffer Java antes para iniciar o jdtls", vim.log.levels.ERROR)
		return
	end

	dap.run(configuration)
end

function M.setup()
	local complete = function()
		return { "full", "rhsysutil", "rhsysejb", "rhsysweb" }
	end

	vim.api.nvim_create_user_command("AdmrhCompile", function(opts)
		local argument = opts.args
		M.compile({
			full = argument == "full",
			only = (argument ~= "" and argument ~= "full") and argument or nil,
		})
	end, {
		nargs = "?",
		complete = complete,
		desc = "Java: compile the admrh projects into the deploy staging",
	})

	vim.api.nvim_create_user_command("AdmrhDeploy", function(opts)
		local check = opts.args == "check"
		M.compile({
			on_done = function(ok)
				if not ok then
					return
				end

				M.assemble(function()
					if check then
						M.check()
					else
						M.publish()
					end
				end)
			end,
		})
	end, {
		nargs = "?",
		complete = function()
			return { "check" }
		end,
		desc = "Java: compile, assemble and publish the admrh deployment",
	})

	vim.api.nvim_create_user_command("AdmrhStart", M.start, {
		desc = "Java: start the local WildFly server",
	})

	vim.api.nvim_create_user_command("AdmrhAttach", M.attach, {
		desc = "Java: attach the debugger to the local WildFly server",
	})
end

return M
