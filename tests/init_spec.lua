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
  local notes
  local restore_notify

  before_each(function()
    orig_ui_open = vim.ui.open
    captured_url = nil
    vim.ui.open = function(url)
      captured_url = url
    end
    notes, restore_notify = helpers.record_notify()
  end)

  after_each(function()
    vim.ui.open = orig_ui_open
    restore_notify()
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

  it("opens the target of a symlinked file", function()
    local repo = helpers.make_repo()
    local hash = helpers.commit_file(repo, "a.lua", { "one" })
    vim.cmd.edit(helpers.link_outside(repo .. "/a.lua"))

    git_trace.browse_open()
    helpers.wait_for(function()
      return captured_url ~= nil or #notes > 0
    end)

    assert.equals("https://github.com/octo/demo/blob/" .. hash .. "/a.lua#L1", captured_url)
  end)

  it("shows the URL when no browser can be opened", function()
    local repo = helpers.make_repo()
    local hash = helpers.commit_file(repo, "a.lua", { "one" })
    vim.cmd.edit(repo .. "/a.lua")
    vim.ui.open = function()
      return nil, "vim.ui.open: no handler found (tried: xdg-open)"
    end

    git_trace.browse_open()
    helpers.wait_for(function()
      return #notes > 0
    end)

    assert.same({
      msg = "[git-trace] Could not open the browser (vim.ui.open: no handler found (tried: xdg-open)): "
        .. "https://github.com/octo/demo/blob/"
        .. hash
        .. "/a.lua#L1",
      level = vim.log.levels.ERROR,
    }, notes[1])
  end)
end)
