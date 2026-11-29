local git_trace = require("git-trace")
local helpers = require("tests.helpers")

describe("git-trace setup", function()
  it("can be called twice without error", function()
    assert.has_no.errors(function()
      git_trace.setup({})
      git_trace.setup({})
    end)
  end)
end)

describe("browse_open", function()
  local orig_ui_open
  local captured_url

  before_each(function()
    orig_ui_open = vim.ui.open
    captured_url = nil
    vim.ui.open = function(url)
      captured_url = url
    end
  end)

  after_each(function()
    vim.ui.open = orig_ui_open
    vim.cmd("silent! %bwipeout!")
  end)

  it("passes Visual range line1/line2 to build_file_url", function()
    local repo = helpers.make_repo()
    local hash = helpers.commit_file(repo, "src/file.lua", { "one" })
    vim.cmd.edit(repo .. "/src/file.lua")

    git_trace.browse_open({ range = 2, line1 = 10, line2 = 20 })
    helpers.wait_for(function()
      return captured_url ~= nil
    end)

    assert.equals("https://github.com/octo/demo/blob/" .. hash .. "/src/file.lua#L10-L20", captured_url)
  end)
end)
