local config = require("git-trace.config")
local system = require("git-trace.system")

local M = {}

local ZERO_HASH_PATTERN = "^0+$"
local GIT_NOT_FOUND = "git not found. Please install git."

---Parse the first commit hash from git blame --porcelain output.
---@param output string
---@return string|nil hash
function M.parse_blame_porcelain(output)
  if not output or output == "" then
    return nil
  end
  local hash = output:match("^(%x+)")
  if not hash or hash:match(ZERO_HASH_PATTERN) then
    return nil
  end
  return hash
end

---Run git blame for a single line asynchronously.
---@param file string absolute file path
---@param line integer 1-based line number
---@param contents string|nil text to blame instead of the file on disk
---@param callback fun(hash: string|nil, err: string|nil)
function M.blame_line(file, line, contents, callback)
  local line_range = ("%d,%d"):format(line, line)
  local cmd = { config.values.git_path, "blame", "-L", line_range, "--porcelain" }
  if contents then
    vim.list_extend(cmd, { "--contents", "-" })
  end
  vim.list_extend(cmd, { "--", file })

  system.run(cmd, {
    cwd = vim.fn.fnamemodify(file, ":h"),
    stdin = contents,
    missing = GIT_NOT_FOUND,
    failed = "git blame failed",
  }, function(stdout, err)
    -- git refuses to blame a file that is not in HEAD yet, so none of its lines are committed.
    -- Only the "fatal:" prefix of this message is translated, so the rest is matched.
    if err and err:find("no such path '.*' in HEAD") then
      callback(nil, nil)
      return
    end
    if err then
      callback(nil, err)
      return
    end
    callback(M.parse_blame_porcelain(stdout), nil)
  end)
end

---Run git and pass its trimmed stdout to the callback.
---@param args string[]
---@param cwd string
---@param failed string message when git fails without writing to stderr
---@param callback fun(out: string|nil, err: string|nil)
local function git_output(args, cwd, failed, callback)
  local cmd = vim.list_extend({ config.values.git_path }, args)
  system.run(cmd, { cwd = cwd, missing = GIT_NOT_FOUND, failed = failed }, function(stdout, err)
    callback(stdout and vim.trim(stdout), err)
  end)
end

---Get the repository root directory.
---@param cwd string directory to run git from
---@param callback fun(root: string|nil, err: string|nil)
function M.repo_root(cwd, callback)
  git_output({ "rev-parse", "--show-toplevel" }, cwd, "Not a git repository", callback)
end

---Get the current HEAD commit hash.
---@param cwd string directory to run git from
---@param callback fun(hash: string|nil, err: string|nil)
function M.head_hash(cwd, callback)
  git_output({ "rev-parse", "HEAD" }, cwd, "git rev-parse failed", callback)
end

---Get the remote URL for origin.
---@param cwd string directory to run git from
---@param callback fun(url: string|nil, err: string|nil)
function M.remote_url(cwd, callback)
  git_output({ "remote", "get-url", "origin" }, cwd, "Failed to get remote URL", callback)
end

return M
