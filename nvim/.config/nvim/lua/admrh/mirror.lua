local paths = require("admrh.paths")

local M = {}

M.source_roots = {
	"rhsysweb/src",
	"rhsysweb/WebContent",
	"rhsysejb/ejbModule",
	"rhsysutil/src",
}
M.xcape_root = "xcape"

local root_excludes = {
	["rhsysweb/WebContent"] = { "/WEB-INF/lib/", "/WEB-INF/classes/" },
}

local excludes = {
	".svn/",
	"*.class",
	"*.jar",
	"*.zip",
	"*.png",
	"*.jpg",
	"*.jpeg",
	"*.gif",
	"*.ico",
	"*.pdf",
	"*.jasper",
	"*.woff",
	"*.woff2",
	"*.ttf",
	"*.eot",
}

local min_interval = 60
local marker = paths.join(paths.mirror, ".admrh-mirror-ready")

local state = {
	running = false,
	pending = false,
	last = 0,
}

local function roots()
	local all = vim.list_extend({}, M.source_roots)
	all[#all + 1] = M.xcape_root

	return all
end

local function rsync_cmd(root)
	local cmd = { "nice", "-n", "10", "ionice", "-c3", "rsync", "-a", "--delete", "--delete-excluded" }

	for _, pattern in ipairs(excludes) do
		cmd[#cmd + 1] = "--exclude=" .. pattern
	end
	for _, pattern in ipairs(root_excludes[root] or {}) do
		cmd[#cmd + 1] = "--exclude=" .. pattern
	end

	cmd[#cmd + 1] = paths.join(paths.workspace, root) .. "/"
	cmd[#cmd + 1] = paths.join(paths.mirror, root) .. "/"

	return cmd
end

function M.ready()
	return vim.uv.fs_stat(marker) ~= nil
end

function M.status()
	local stat = vim.uv.fs_stat(marker)

	return {
		ready = stat ~= nil,
		running = state.running,
		synced_at = stat and stat.mtime.sec or nil,
	}
end

function M.dir(root)
	if root and M.ready() then
		return paths.join(paths.mirror, root)
	end

	return M.ready() and paths.mirror or nil
end

local function finish(failures, started, verbose)
	state.running = false
	state.last = os.time()

	if #failures == 0 then
		vim.fn.writefile({ tostring(state.last) }, marker)
		if verbose then
			vim.notify(string.format("admrh: espelho sincronizado em %.1fs", (vim.uv.hrtime() - started) / 1e9))
		end
	else
		vim.notify("admrh: falha ao sincronizar o espelho: " .. table.concat(failures, ", "), vim.log.levels.WARN)
	end

	if state.pending then
		state.pending = false
		M.sync({ force = true })
	end
end

function M.sync(opts)
	opts = opts or {}

	if state.running then
		state.pending = state.pending or opts.force == true
		return
	end

	if not opts.force and os.time() - state.last < min_interval then
		return
	end

	if vim.fn.isdirectory(paths.workspace) == 0 then
		return
	end

	state.running = true
	vim.fn.mkdir(paths.mirror, "p")
	local started = vim.uv.hrtime()
	local queue = roots()
	local failures = {}

	local function step(index)
		local root = queue[index]
		if not root then
			finish(failures, started, opts.verbose)
			return
		end

		if vim.fn.isdirectory(paths.join(paths.workspace, root)) == 0 then
			step(index + 1)
			return
		end

		vim.fn.mkdir(paths.join(paths.mirror, root), "p")
		vim.system(rsync_cmd(root), { text = true }, function(result)
			vim.schedule(function()
				if result.code ~= 0 then
					failures[#failures + 1] = root
				end
				step(index + 1)
			end)
		end)
	end

	if opts.verbose then
		vim.notify("admrh: sincronizando espelho de busca...")
	end

	step(1)
end

local function excluded(relative)
	if relative:match("/%.svn/") then
		return true
	end

	for _, pattern in ipairs(excludes) do
		local extension = pattern:match("^%*(%..+)$")
		if extension and vim.endswith(relative:lower(), extension) then
			return true
		end
	end

	return false
end

function M.copy_file(path)
	local relative = paths.relative(path)
	if not relative or not M.ready() or excluded(relative) then
		return
	end

	for _, root in ipairs(roots()) do
		if vim.startswith(relative, root .. "/") then
			for _, pattern in ipairs(root_excludes[root] or {}) do
				if vim.startswith(relative, root .. pattern) then
					return
				end
			end

			local target = paths.join(paths.mirror, relative)
			vim.fn.mkdir(vim.fn.fnamemodify(target, ":h"), "p")
			vim.uv.fs_copyfile(path, target)
			return
		end
	end
end

return M
