local M = {}

local health = vim.health

function M.check()
	health.start("session.nvim")
	if vim.fn.has("nvim-0.12") == 1 then
		health.ok("Neovim 0.12+ is available")
	else
		health.error("Neovim 0.12+ is required")
	end

	if vim.fn.exists(":mksession") == 2 then
		health.ok("`:mksession` is available")
	else
		health.error("`:mksession` is required")
	end
end

return M
