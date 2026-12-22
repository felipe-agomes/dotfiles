local M = {}

local function format_selection()
	vim.lsp.buf.format({ async = true, name = "jdtls" })
end

local function refuse_full_format()
	vim.notify(
		"admrh: selecione um trecho (visual) para formatar; o arquivo inteiro nao e formatado",
		vim.log.levels.WARN
	)
end

function M.setup(buf)
	if vim.b[buf].admrh_buffer then
		return
	end
	vim.b[buf].admrh_buffer = true

	vim.bo[buf].backupcopy = "yes"

	if vim.bo[buf].filetype == "java" then
		vim.keymap.set("n", "grf", refuse_full_format, { buffer = buf, desc = "Format: Selection only (ADMRH)" })
		vim.keymap.set("x", "grf", format_selection, { buffer = buf, desc = "Format: Selection (jdtls)" })
	end
end

return M
