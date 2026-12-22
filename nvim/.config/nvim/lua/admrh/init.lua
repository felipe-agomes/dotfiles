local paths = require("admrh.paths")

local M = {}

local group = vim.api.nvim_create_augroup("admrh", { clear = true })
local active = false

local function activate()
	if active then
		return
	end
	active = true

	vim.fn.mkdir(paths.backup, "p")
	vim.opt.backupdir = paths.backup .. "//"

	local mirror = require("admrh.mirror")
	mirror.sync()

	vim.api.nvim_create_autocmd("FocusGained", {
		group = group,
		callback = function()
			mirror.sync()
		end,
	})

	vim.api.nvim_create_autocmd("BufWritePost", {
		group = group,
		pattern = paths.workspace .. "/*",
		callback = function(args)
			mirror.copy_file(vim.api.nvim_buf_get_name(args.buf))
		end,
	})
end

local function enter_buffer(buf)
	if vim.bo[buf].buftype ~= "" then
		return
	end

	activate()
	require("admrh.buffer").setup(buf)
	require("admrh.keymaps").apply(buf)
end

local function update_cwd()
	local keymaps = require("admrh.keymaps")

	if paths.cwd_inside() then
		activate()
		keymaps.apply_global()
	else
		keymaps.restore_global()
	end
end

function M.attach_java(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	if not paths.contains(name) then
		return false
	end

	if vim.bo[buf].buftype == "" and paths.is_java_source(name) then
		require("admrh.jdtls").start(buf)
	end

	return true
end

local function command(name, fn, opts)
	vim.api.nvim_create_user_command(name, fn, vim.tbl_extend("force", { desc = "ADMRH: " .. name }, opts or {}))
end

local function jdtls(action)
	return function()
		require("admrh.jdtls")[action]()
	end
end

local function create_commands()
	require("admrh.deploy").setup()
	require("admrh.test").setup()

	command("AdmrhMirrorSync", function()
		require("admrh.mirror").sync({ force = true, verbose = true })
	end)
	command("AdmrhGrep", function()
		require("admrh.search").live_grep("sources")
	end)
	command("AdmrhGrepXcape", function()
		require("admrh.search").live_grep("xcape")
	end)
	command("AdmrhFiles", function()
		require("admrh.search").files()
	end)
	command("AdmrhJdtRestart", jdtls("restart"))
	command("AdmrhJdtRegenerate", jdtls("regenerate"))
	command("AdmrhJdtWipe", jdtls("wipe_data"))
	command("AdmrhJdtLogs", jdtls("show_logs"))
	command("JdtRegenerateWorkspace", jdtls("regenerate"))
end

function M.setup()
	create_commands()

	vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
		group = group,
		pattern = paths.workspace .. "/*",
		callback = function(args)
			enter_buffer(args.buf)
		end,
	})

	vim.api.nvim_create_autocmd({ "VimEnter", "DirChanged" }, {
		group = group,
		callback = update_cwd,
	})
end

return M
