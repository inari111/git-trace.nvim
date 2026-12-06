if vim.g.loaded_git_trace then
  return
end
vim.g.loaded_git_trace = true

if vim.fn.has("nvim-0.10.0") == 0 then
  vim.notify("[git-trace] Requires Neovim >= 0.10.0", vim.log.levels.ERROR)
  return
end

vim.api.nvim_create_user_command("GitTracePR", function()
  require("git-trace").open_pr()
end, { desc = "Open PR for current line in browser" })

vim.api.nvim_create_user_command("GitTracePRCopy", function()
  require("git-trace").copy_pr_url()
end, { desc = "Copy PR URL for current line" })

vim.api.nvim_create_user_command("GitTraceOpen", function(cmd_opts)
  require("git-trace").browse_open(cmd_opts)
end, { range = true, desc = "Open file/selection on GitHub" })

vim.api.nvim_create_user_command("GitTraceReview", function(opts)
  require("git-trace.review").start(opts.args)
end, {
  nargs = "?",
  complete = function(lead)
    return vim.tbl_filter(function(state)
      return vim.startswith(state, lead)
    end, { "open", "merged", "all" })
  end,
  desc = "Review GitHub pull requests in Neovim",
})
