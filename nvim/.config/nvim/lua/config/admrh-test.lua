-- Testes unitarios do ADMRH (~/dev/admrh-tests), fora do workspace SVN.
--
-- :AdmrhTest [--fresh] [classe ...]
--   Executa todos os testes ou apenas as classes informadas.
--   A saida aparece em um split inferior e as falhas vao para o quickfix.
--
-- :AdmrhTestBuffer[!]
--   Executa o teste correspondente ao buffer atual. Funciona tanto em um
--   arquivo de teste (FooTest.java) quanto no fonte original (Foo.java ->
--   com.pacote.FooTest). O ! forca --fresh (recompila o projeto do fonte,
--   ignorando os bin/ do Eclipse).

local M = {}

local root = vim.env.ADMRH_TESTS or vim.fn.expand("~/dev/admrh-tests")
local script = root .. "/run-tests.sh"
local failures_file = root .. "/build/failures.tsv"

local out_buf
local running = false

local function notify(message, level)
	vim.notify("admrh-test: " .. message, level or vim.log.levels.INFO)
end

function M.is_running()
	return running
end

local function test_classes()
	local files = vim.fn.glob(root .. "/src/**/*.java", false, true)
	local classes = {}

	for _, file in ipairs(files) do
		local relative = file:sub(#root + 6, -6)
		classes[#classes + 1] = relative:gsub("/", ".")
	end

	table.sort(classes)

	return classes
end

local function class_file(class_name)
	return root .. "/src/" .. class_name:gsub("%.", "/") .. ".java"
end

local function test_class_for_buffer()
	local name = vim.api.nvim_buf_get_name(0)
	if name == "" or vim.bo.buftype ~= "" then
		return nil
	end

	-- Buffer que ja e um teste do repositorio.
	local relative = name:match("^" .. vim.pesc(root) .. "/src/(.+)$")
	if relative then
		return (relative:gsub("%.java$", ""):gsub("/", "."))
	end

	-- Buffer de fonte do projeto: procura o teste de mesmo nome.
	local package
	local total = vim.api.nvim_buf_line_count(0)
	for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, math.min(total, 80), false)) do
		package = line:match("^%s*package%s+([%w_%.]+)%s*;")
		if package then
			break
		end
	end

	local base = vim.fn.fnamemodify(name, ":t:r")
	if not package or base == "" then
		return nil
	end

	local candidate = package .. "." .. base .. "Test"
	if vim.fn.filereadable(class_file(candidate)) == 0 then
		return nil
	end

	return candidate
end

local function output_buffer()
	if out_buf and vim.api.nvim_buf_is_valid(out_buf) then
		for _, win in ipairs(vim.api.nvim_list_wins()) do
			if vim.api.nvim_win_get_buf(win) == out_buf then
				vim.api.nvim_set_current_win(win)
				return out_buf
			end
		end
	else
		out_buf = vim.api.nvim_create_buf(false, true)
		vim.bo[out_buf].bufhidden = "hide"
		vim.bo[out_buf].filetype = "text"
		vim.bo[out_buf].swapfile = false
	end

	vim.cmd("botright 14split")
	vim.api.nvim_win_set_buf(0, out_buf)

	return out_buf
end

local function set_output(lines)
	if not out_buf or not vim.api.nvim_buf_is_valid(out_buf) then
		return
	end

	vim.bo[out_buf].modifiable = true
	vim.api.nvim_buf_set_lines(out_buf, 0, -1, false, lines)
	vim.bo[out_buf].modifiable = false
end

local function load_failures()
	local items = {}

	if vim.fn.filereadable(failures_file) ~= 0 then
		for _, line in ipairs(vim.fn.readfile(failures_file)) do
			local class, method, lnum, message = line:match("^(.-)\t(.-)\t(%-?%d+)\t(.*)$")
			if class and class ~= "" then
				items[#items + 1] = {
					filename = class_file(class),
					lnum = math.max(1, tonumber(lnum) or 1),
					col = 1,
					text = class .. "." .. method .. ": " .. message,
					type = "E",
				}
			end
		end
	end

	vim.fn.setqflist(items, "r")

	return #items
end

local function counts(output)
	local found = tonumber(output:match("%[%s*(%d+) tests found"))
	local ok = tonumber(output:match("%[%s*(%d+) tests successful"))
	local failed = tonumber(output:match("%[%s*(%d+) tests failed"))

	return found, ok, failed
end

local function finish(result)
	running = false

	local output = (result.stdout or "") .. (result.stderr or "")
	local lines = vim.split(output, "\n", { plain = true })
	while #lines > 0 and lines[#lines] == "" do
		table.remove(lines)
	end
	set_output(lines)

	local failures = load_failures()
	local found, ok, failed = counts(output)

	if result.code == 0 then
		notify(string.format("testes OK (%d/%d)", ok or found or 0, found or 0))
	elseif result.code == 2 then
		notify("nenhum teste encontrado ou classe invalida; veja a saida", vim.log.levels.WARN)
	else
		notify(string.format("%d teste(s) falharam; veja a saida e o quickfix", failed or failures), vim.log.levels.ERROR)
		if failures > 0 then
			vim.cmd("copen")
		end
	end
end

function M.run(args)
	if running then
		notify("testes em andamento", vim.log.levels.WARN)
		return
	end

	if vim.fn.executable(script) == 0 then
		notify("runner nao encontrado: " .. script, vim.log.levels.ERROR)
		return
	end

	running = true
	vim.fn.delete(failures_file)
	output_buffer()
	set_output({ "admrh-test: rodando " .. table.concat(args, " ") .. " ..." })

	local cmd = { script }
	vim.list_extend(cmd, args)

	vim.system(cmd, { cwd = root, text = true }, function(result)
		vim.schedule(function()
			finish(result)
		end)
	end)
end

function M.run_buffer(fresh)
	local class = test_class_for_buffer()
	if not class then
		notify("nenhum teste corresponde ao buffer atual", vim.log.levels.WARN)
		return
	end

	local args = {}
	if fresh then
		args[#args + 1] = "--fresh"
	end
	args[#args + 1] = class

	M.run(args)
end

function M.setup()
	vim.api.nvim_create_user_command("AdmrhTest", function(opts)
		M.run(opts.fargs)
	end, {
		nargs = "*",
		complete = test_classes,
		desc = "Test: run the admrh unit tests (args: --fresh [class...])",
	})

	vim.api.nvim_create_user_command("AdmrhTestBuffer", function(opts)
		M.run_buffer(opts.bang)
	end, {
		bang = true,
		desc = "Test: run the admrh test for the current buffer (! = --fresh)",
	})
end

return M
