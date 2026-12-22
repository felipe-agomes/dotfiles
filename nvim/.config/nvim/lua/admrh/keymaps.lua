local M = {}

local function search(name, scope)
	return function()
		require("admrh.search")[name](scope)
	end
end

local specs = {
	{ "n", "<leader>ac", "<cmd>AdmrhCompile<cr>", "ADMRH: Compile (incremental)" },
	{ "n", "<leader>aC", "<cmd>AdmrhCompile full<cr>", "ADMRH: Compile (full)" },
	{ "n", "<leader>aD", "<cmd>AdmrhDeploy<cr>", "ADMRH: Deploy" },
	{ "n", "<leader>ad", "<cmd>AdmrhDeploy check<cr>", "ADMRH: Deploy check (diff)" },
	{ "n", "<leader>at", "<cmd>AdmrhTestBuffer<cr>", "ADMRH: Test buffer" },
	{ "n", "<leader>aT", "<cmd>AdmrhTest<cr>", "ADMRH: Test all" },
	{ "n", "<leader>as", "<cmd>AdmrhStart<cr>", "ADMRH: Start WildFly" },
	{ "n", "<leader>aa", "<cmd>AdmrhAttach<cr>", "ADMRH: Attach debugger" },
	{ "n", "<leader>ag", search("live_grep", "sources"), "ADMRH: Grep sources" },
	{ "n", "<leader>aw", search("grep_cword", "sources"), "ADMRH: Grep word" },
	{ "n", "<leader>ax", search("live_grep", "xcape"), "ADMRH: Grep xcape" },
	{ "n", "<leader>af", search("files"), "ADMRH: Files" },
	{ "n", "<leader>am", "<cmd>AdmrhMirrorSync<cr>", "ADMRH: Sync search mirror" },
	{ "n", "<leader>ar", "<cmd>AdmrhJdtRestart<cr>", "ADMRH: Restart jdtls" },
	{ "n", "<leader>aR", "<cmd>AdmrhJdtRegenerate<cr>", "ADMRH: Regenerate jdtls workspace" },
	{ "n", "<leader>al", "<cmd>AdmrhJdtLogs<cr>", "ADMRH: jdtls logs" },
	{ "n", "<leader>ah", "<cmd>checkhealth admrh<cr>", "ADMRH: Health" },
	{ "n", "<leader>sg", search("live_grep", "sources"), "Search: Grep (ADMRH)" },
	{ "n", "<leader>sw", search("grep_cword", "sources"), "Search: Word Under Cursor (ADMRH)" },
	{ "n", "<leader>sW", search("grep_cWORD", "sources"), "Search: WORD Under Cursor (ADMRH)" },
	{ "v", "<leader>sv", search("grep_visual", "sources"), "Search: Visual Selection (ADMRH)" },
	{ "n", "<leader><space>", search("files"), "File: Files (ADMRH)" },
}

local saved

local function global_map(mode, lhs)
	local wanted = vim.keycode(lhs)
	for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
		if vim.keycode(map.lhs) == wanted then
			return map
		end
	end

	return nil
end

function M.apply(buf)
	for _, spec in ipairs(specs) do
		vim.keymap.set(spec[1], spec[2], spec[3], { buffer = buf, desc = spec[4], silent = true })
	end
end

function M.apply_global()
	if saved then
		return
	end

	saved = {}
	for _, spec in ipairs(specs) do
		saved[#saved + 1] = { mode = spec[1], lhs = spec[2], map = global_map(spec[1], spec[2]) }
	end

	M.apply(nil)
end

function M.restore_global()
	if not saved then
		return
	end

	for _, entry in ipairs(saved) do
		pcall(vim.keymap.del, entry.mode, entry.lhs)
		if entry.map then
			pcall(vim.fn.mapset, entry.map)
		end
	end

	saved = nil
end

return M
