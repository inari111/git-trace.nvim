local M = {}

---@class GitTraceProvider
---@field find_prs fun(hash: string, cwd: string, callback: fun(prs: table[]|nil, err: string|nil))
---@field build_file_url fun(remote_url: string, hash: string, rel_path: string, start_line: integer|nil, end_line: integer|nil): string|nil

---Resolve the provider based on remote URL.
---Currently only GitHub is supported.
---@param remote_url string
---@return GitTraceProvider|nil provider module
function M.resolve(remote_url)
  if not remote_url then
    return nil
  end
  if remote_url:match("github%.com") then
    return require("git-trace.provider.github")
  end
  return nil
end

return M
