local paths = require("admrh.paths")
local mirror = require("admrh.mirror")

local M = {}

local rg_flags = "--column --line-number --no-heading --color=always --smart-case --max-columns=4096 --encoding latin1"

local file_excludes = {
	"!**/bin/**",
	"!**/WEB-INF/classes/**",
	"!*.class",
	"!*.jar",
	"!RemoteSystemsTempFiles/**",
}

local function globs(list)
	return table.concat(
		vim.tbl_map(function(glob)
			return "-g " .. vim.fn.shellescape(glob)
		end, list),
		" "
	)
end

local function source_globs()
	local list = vim.tbl_map(function(root)
		return root .. "/**"
	end, mirror.source_roots)
	list[#list + 1] = "!rhsysweb/WebContent/WEB-INF/lib/**"
	list[#list + 1] = "!rhsysweb/WebContent/WEB-INF/classes/**"

	return globs(list)
end

local scopes = {
	sources = {
		prompt = "ADMRH Grep> ",
		cwd = function()
			return paths.workspace
		end,
		dir = function(base)
			return base
		end,
		filter = source_globs,
	},
	xcape = {
		prompt = "ADMRH xcape> ",
		cwd = function()
			return paths.join(paths.workspace, mirror.xcape_root)
		end,
		dir = function(base)
			return paths.join(base, mirror.xcape_root)
		end,
		filter = function()
			return ""
		end,
	},
}

local function base_dir()
	if mirror.ready() then
		return paths.mirror
	end

	vim.notify("admrh: espelho ainda nao sincronizado; buscando direto no /mnt/c (lento)", vim.log.levels.WARN)
	mirror.sync({ force = true })

	return paths.workspace
end

local function grep_opts(scope_name, extra)
	local scope = scopes[scope_name or "sources"]
	local dir = scope.dir(base_dir())
	local cmd = string.format("cd %s && rg %s %s -e", vim.fn.shellescape(dir), rg_flags, scope.filter())

	return vim.tbl_extend("force", {
		cmd = cmd,
		cwd = scope.cwd(),
		prompt = scope.prompt,
	}, extra or {})
end

function M.live_grep(scope)
	require("fzf-lua").live_grep(grep_opts(scope))
end

function M.grep_cword(scope)
	require("fzf-lua").grep_cword(grep_opts(scope))
end

function M.grep_cWORD(scope)
	require("fzf-lua").grep_cWORD(grep_opts(scope))
end

function M.grep_visual(scope)
	require("fzf-lua").grep_visual(grep_opts(scope))
end

function M.files()
	require("fzf-lua").files({
		cwd = paths.workspace,
		prompt = "ADMRH Files> ",
		cmd = "rg --files --color=never " .. globs(file_excludes),
	})
end

return M
