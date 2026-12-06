-- Plenary starts the test Neovim with --noplugin, so the plugin file is sourced here explicitly.
-- This file never calls setup(), which is what users who skip it get.
describe("plugin/git-trace.lua", function()
  it("defines the commands without setup()", function()
    vim.cmd("runtime plugin/git-trace.lua")
    local commands = vim.api.nvim_get_commands({})
    for _, name in ipairs({ "GitTracePR", "GitTracePRCopy", "GitTraceOpen", "GitTraceReview" }) do
      assert.is_not_nil(commands[name], name)
    end
    assert.equals(".", commands.GitTraceOpen.range)
  end)
end)
