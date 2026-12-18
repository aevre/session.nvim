local test_file = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
local tmp = vim.fn.tempname()
if vim.env.SESSION_AUTOSAVE_CHILD then
	local session = require("session")
	session.setup({
		dir = vim.env.SESSION_TEST_DIR,
		autosave = vim.env.SESSION_AUTOSAVE_ENABLED == "1",
	})
	vim.cmd("edit " .. vim.fn.fnameescape(vim.env.SESSION_TEST_DIR .. "/project/one.txt"))
	return
end

vim.fn.mkdir(tmp .. "/project/.git", "p")
vim.fn.mkdir(tmp .. "/sessions", "p")
vim.fn.writefile({ "one" }, tmp .. "/project/one.txt")
vim.cmd("cd " .. vim.fn.fnameescape(tmp .. "/project"))
vim.cmd("edit " .. vim.fn.fnameescape(tmp .. "/project/one.txt"))
local session = require("session")
assert(type(session.delete_select) == "function")
assert(type(session.rename_select) == "function")
session.setup({ dir = tmp .. "/sessions", autosave = false })
session.setup({ dir = tmp .. "/sessions", autosave = false })
assert(
	vim.fn.exists(":SessionSave") == 2,
	"setup should support plugin defaults followed by user options"
)
assert(vim.fn.exists(":SessionDelete") == 2)
assert(vim.fn.exists(":SessionRename") == 2)
assert(vim.fn.exists(":SessionDeleteSelect") == 2)
assert(vim.fn.exists(":SessionRenameSelect") == 2)
assert(vim.fn.exists(":SessionInfo") == 2)

local Project = require("session.project")
local get_clients = vim.lsp.get_clients
rawset(vim.lsp, "get_clients", function()
	return {
		{ config = { root_dir = tmp } },
		{ config = { root_dir = tmp .. "/other" } },
		{ config = {}, workspace_folders = { { uri = "file://" .. tmp .. "/project" } } },
	}
end)
assert(Project.root() == tmp .. "/project", "use the deepest containing LSP workspace")
rawset(vim.lsp, "get_clients", get_clients)

local Storage = require("session.storage")
local root_path = Storage.path(tmp .. "/sessions", "/", "root")
assert(
	root_path:match(vim.fn.sha256("/") .. "%-%-root%.vim$"),
	"session storage should preserve the filesystem root"
)

local original_buf = vim.api.nvim_get_current_buf()
local oil_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(oil_buf, "oil:///tmp/session-test")
vim.bo[oil_buf].filetype = "oil"
vim.bo[oil_buf].buflisted = true
vim.api.nvim_win_set_buf(0, oil_buf)
local path, err = session.save("review")
assert(path, err)
assert(
	vim.api.nvim_get_current_buf() == oil_buf,
	"saving should restore the excluded current buffer"
)
assert(vim.bo[oil_buf].buflisted, "saving should restore the excluded buffer's listed state")
assert(not table.concat(vim.fn.readfile(path), "\n"):find("oil:///tmp/session-test", 1, true))
vim.api.nvim_win_set_buf(0, original_buf)
vim.api.nvim_buf_delete(oil_buf, { force = true })
assert(path:match("%x+%-%-review%.vim$"))
assert(#session.list() == 1)
assert(session.list()[1].root == tmp .. "/project")
assert(session.active().name == "review")
local duplicate, duplicate_err = session.save("review")
assert(not duplicate and duplicate_err == "session already exists")
vim.fn.mkdir(tmp .. "/other", "p")
vim.cmd.cd(tmp .. "/other")
assert(session.save("review", true) == path)
assert(vim.fn.getcwd() == tmp .. "/other", "saving must preserve the current working directory")

vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
vim.bo.modified = false
local older_path = assert(session.save("older"))
local default_path = assert(session.save(nil))
assert(default_path ~= path)
assert(vim.uv.fs_utime(default_path, 200, 200))
assert(vim.uv.fs_utime(path, 100, 100))
assert(vim.uv.fs_utime(older_path, 50, 50))
local stat = vim.uv.fs_stat
local stat_calls = {}
rawset(vim.uv, "fs_stat", function(filename, ...)
	stat_calls[filename] = (stat_calls[filename] or 0) + 1
	return stat(filename, ...)
end)
local records = session.list()
rawset(vim.uv, "fs_stat", stat)
assert(records[1].name == "default" and records[2].name == "review", "list newest first")
assert(#records == 3 and records[3].path == older_path)
for _, record in ipairs(records) do
	assert(stat_calls[record.path] == 1, "stat each session once")
end
assert(vim.uv.fs_unlink(older_path))
assert(vim.uv.fs_utime(path, 200, 200))
assert(session.list()[1].name == "default", "equal mtimes sort by path")
assert(session.load("review"))
assert(session.active().name == "review")

local manager = require("session.manager")
local active_before_failed_load = session.active()
local missing_session = tmp .. "/missing-session.vim"
session.setup({ dir = tmp .. "/sessions", autosave = false, autosave_on_switch = true })
local failed_load, failed_load_err = manager.load_record({
	path = missing_session,
	root = tmp .. "/project",
	name = "missing",
})
assert(not failed_load and failed_load_err, "missing session should fail to load")
assert(Storage.read(path), "switch autosave should write the active session before loading")
assert(session.active() == active_before_failed_load, "failed load must preserve active identity")
session.setup({ dir = tmp .. "/sessions", autosave = false })
local original_notify = vim.notify
local info_message
rawset(vim, "notify", function(message)
	info_message = message
end)
vim.cmd("SessionInfo")
assert(info_message:find("Session: review", 1, true))
assert(info_message:find("Project: " .. tmp .. "/project", 1, true))
rawset(vim, "notify", original_notify)
assert(
	vim.fn.getcwd() == tmp .. "/project",
	"loading must use the session root instead of its saved cwd"
)

local last = session.last()
assert(last)
assert(session.list()[1].path == path or session.list()[1].path == default_path)
assert(session.load("review"))

local original_select, original_input = vim.ui.select, vim.ui.input
rawset(vim.ui, "select", function(items, _, callback)
	assert(
		items[1].path == session.active().path,
		"interactive rename should put the active session first"
	)
	callback(items[1])
end)
rawset(vim.ui, "input", function(_, callback)
	callback("renamed")
end)
local renamed_path = assert(session.rename("renamed"))
assert(not vim.uv.fs_stat(path))
assert(vim.uv.fs_stat(renamed_path))
assert(session.active().path == renamed_path and session.active().name == "renamed")
assert(Storage.read(renamed_path).name == "renamed")
local conflict, conflict_err = session.rename("default")
assert(not conflict and conflict_err == "session already exists")
local selected_rename
rawset(vim.ui, "select", function(items, _, callback)
	for _, record in ipairs(items) do
		if record.name == "default" then
			selected_rename = record
			callback(record)
			return
		end
	end
	error("interactive rename did not list the default session")
end)
rawset(vim.ui, "input", function(_, callback)
	callback("default-renamed")
end)
vim.cmd("SessionRenameSelect")
assert(selected_rename.name == "default")
assert(Storage.read(Storage.path(tmp .. "/sessions", tmp .. "/project", "default-renamed")))
assert(
	session.active().name == "renamed",
	"renaming another listed session must not change active identity"
)
local original_confirm = vim.fn.confirm
rawset(vim.fn, "confirm", function(message)
	assert(message:find("Name: renamed", 1, true))
	assert(message:find("Project: " .. tmp .. "/project", 1, true))
	assert(message:find("This cannot be undone.", 1, true))
	return 1
end)
assert(session.delete() == false)
rawset(vim.fn, "confirm", original_confirm)
rawset(vim.ui, "select", function(items, _, callback)
	for _, record in ipairs(items) do
		if record.name == "renamed" then
			callback(record)
			return
		end
	end
	error("interactive delete did not list the renamed session")
end)
vim.cmd("SessionDeleteSelect!")
rawset(vim.ui, "select", original_select)
rawset(vim.ui, "input", original_input)
assert(not vim.uv.fs_stat(renamed_path))
assert(session.active() == nil)
info_message = nil
rawset(vim, "notify", function(message)
	info_message = message
end)
vim.cmd("SessionInfo")
assert(info_message == "No active session")
rawset(vim, "notify", original_notify)
local missing, missing_err = session.delete()
assert(not missing and missing_err == "no active session")

local special_dir = tmp .. "/[sessions]"
session.setup({ dir = special_dir, autosave = false })
local special_path = assert(session.save("special"))
assert(
	special_path and #session.list() == 1,
	"session listing should support glob characters in storage paths"
)

local auto_dir = tmp .. "/autosave"
vim.fn.mkdir(auto_dir .. "/project/.git", "p")
vim.fn.writefile({ "autosaved" }, auto_dir .. "/project/one.txt")
local nvim = vim.v.progpath
local command = {
	nvim,
	"--clean",
	"--headless",
	"-u",
	"NONE",
	"--cmd",
	"set rtp^=" .. vim.fn.fnameescape(vim.fn.fnamemodify(test_file, ":h:h")),
	"-l",
	test_file,
}
local env = {
	SESSION_AUTOSAVE_CHILD = "1",
	SESSION_AUTOSAVE_ENABLED = "1",
	SESSION_TEST_DIR = auto_dir .. "/sessions",
}
local result = vim.system(command, { env = env }):wait()
assert(result.code == 0, result.stderr)
local auto_files = vim.fn.glob(auto_dir .. "/sessions/*.vim", false, true)
assert(#auto_files == 1, "VimLeavePre did not write the active default session")
local autosave_off = vim.system(command, {
	env = vim.tbl_extend("force", env, {
		SESSION_AUTOSAVE_ENABLED = "0",
		SESSION_TEST_DIR = auto_dir .. "/disabled",
	}),
}):wait()
assert(autosave_off.code == 0, autosave_off.stderr)
assert(
	#vim.fn.glob(auto_dir .. "/disabled/sessions/*.vim", false, true) == 0,
	"autosave=false should not write a session"
)
print("session.nvim tests passed")
