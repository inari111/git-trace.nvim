local M = {}

-- Keep the developer's global git config (signing, hooks, blame settings) out of the test repositories.
vim.env.GIT_CONFIG_GLOBAL = "/dev/null"
vim.env.GIT_CONFIG_NOSYSTEM = "1"

---Run git in `dir` and return its trimmed output. Fails the test when git fails.
---@param dir string
---@return string
function M.git(dir, ...)
  local out = vim.fn.system({ "git", "-C", dir, "-c", "user.name=test", "-c", "user.email=test@example.com", ... })
  assert(vim.v.shell_error == 0, out)
  return vim.trim(out)
end

---Create an empty repository whose origin is a GitHub remote.
---@return string dir
function M.make_repo()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  -- Neovim names buffers by the real path, so resolve symlinks such as macOS /var -> /private/var.
  dir = assert(vim.uv.fs_realpath(dir))
  M.git(dir, "init", "-q")
  M.git(dir, "remote", "add", "origin", "git@github.com:octo/demo.git")
  return dir
end

---Write `lines` to `dir/name` and commit everything.
---@param dir string
---@param name string
---@param lines string[]
---@param flags? string flags for writefile(), e.g. "b" to omit the final newline
---@return string hash
function M.commit_file(dir, name, lines, flags)
  local path = dir .. "/" .. name
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path, flags or "")
  M.git(dir, "add", "-A")
  M.git(dir, "commit", "-q", "-m", "update " .. name)
  return M.git(dir, "rev-parse", "HEAD")
end

---Create a symlink to `target` in a new directory outside any repository.
---@param target string
---@return string path of the link
function M.link_outside(target)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local link = dir .. "/link.lua"
  assert(vim.uv.fs_symlink(target, link))
  return link
end

---Write a shell script that stands in for an external command.
---@param lines string[] script body after the shebang
---@return string path
function M.fake_executable(lines)
  local path = vim.fn.tempname()
  vim.fn.writefile(vim.list_extend({ "#!/bin/sh" }, lines), path)
  vim.uv.fs_chmod(path, tonumber("755", 8))
  return path
end

---Replace vim.notify with a recorder.
---@return {msg: string, level: integer}[] notes
---@return fun() restore
function M.record_notify()
  local notes = {}
  local orig = vim.notify
  vim.notify = function(msg, level)
    table.insert(notes, { msg = msg, level = level })
  end
  return notes, function()
    vim.notify = orig
  end
end

---Wait until `cond` returns true, failing the test after a timeout.
---@param cond fun(): boolean
function M.wait_for(cond)
  assert(vim.wait(5000, cond, 10), "timed out waiting for the command to finish")
end

return M
