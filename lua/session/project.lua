local M = {}
local startup_cwd = assert(vim.uv.cwd())
-- Neovim 0.12 exposes URI conversion only as a top-level function.
---@diagnostic disable-next-line: deprecated
local uri_to_fname = vim.uri and vim.uri.to_fname or vim.uri_to_fname

local function normalize(path)
	local normalized = vim.fs.normalize(path)
	return normalized ~= "/" and normalized:gsub("/$", "") or normalized
end

---Find the project identity for a buffer using LSP, Git, then startup cwd.
---@param buf? integer
---@return string
function M.root(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	local filename = vim.api.nvim_buf_get_name(buf)
	local start = filename ~= "" and vim.fs.dirname(filename) or startup_cwd
	local best_root

	for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
		local root = client.config.root_dir
		if not root and client.workspace_folders and client.workspace_folders[1] then
			root = uri_to_fname(client.workspace_folders[1].uri)
		end
		if root and vim.fs.relpath(root, start) ~= nil then
			root = normalize(root)
			if not best_root or #root > #best_root then
				best_root = root
			end
		end
	end

	return best_root or normalize(vim.fs.root(start, ".git") or startup_cwd)
end

---Return the cwd captured when this module was first loaded.
---@return string
function M.startup_cwd()
	return startup_cwd
end

return M
