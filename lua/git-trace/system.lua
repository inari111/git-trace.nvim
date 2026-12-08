local M = {}

---@class GitTraceRunOpts
---@field cwd string directory to run the command in
---@field stdin? string text written to the command's stdin
---@field missing string message when the executable is not found
---@field failed string message when the command fails without writing to stderr

---Run an external command and call back on the main loop with its stdout or an error message.
---vim.system() raises when the command cannot start, so that becomes an error message too.
---@param cmd string[]
---@param opts GitTraceRunOpts
---@param callback fun(stdout: string|nil, err: string|nil, code: integer|nil)
---@return vim.SystemObj|nil
function M.run(cmd, opts, callback)
  local ok, process = pcall(vim.system, cmd, { text = true, cwd = opts.cwd, stdin = opts.stdin }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        local stderr = vim.trim(result.stderr or "")
        callback(nil, stderr ~= "" and stderr or opts.failed, result.code)
        return
      end
      callback(result.stdout, nil)
    end)
  end)
  if ok then
    return process
  end
  local msg = vim.fn.executable(cmd[1]) == 0 and opts.missing or tostring(process)
  vim.schedule(function()
    callback(nil, msg)
  end)
end

return M
