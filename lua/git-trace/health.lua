local M = {}

---Report whether the executables the commands need are found (`:checkhealth git-trace`).
function M.check()
  local values = require("git-trace.config").values
  vim.health.start("git-trace")

  if vim.fn.executable(values.git_path) == 1 then
    vim.health.ok("git found: " .. values.git_path)
  else
    vim.health.error("git not found. Please install git.")
  end

  if vim.fn.executable(values.gh_path) == 1 then
    vim.health.ok("gh found: " .. values.gh_path)
  else
    vim.health.warn(
      "gh CLI not found. Install: https://cli.github.com",
      ":GitTracePR and :GitTracePRCopy need gh. :GitTraceOpen works without it."
    )
  end
end

return M
