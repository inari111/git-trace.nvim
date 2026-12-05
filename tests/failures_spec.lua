local helpers = require("tests.helpers")
local config = require("git-trace.config")
local git_trace = require("git-trace")

describe("commands that cannot run", function()
  local repo
  local orig_ui_open
  local notes
  local restore_notify

  local function wait_for_notify()
    helpers.wait_for(function()
      return #notes > 0
    end)
  end

  before_each(function()
    repo = helpers.make_repo()
    helpers.commit_file(repo, "a.lua", { "one" })
    orig_ui_open = vim.ui.open
    vim.ui.open = function() end
    notes, restore_notify = helpers.record_notify()
    vim.cmd.edit(repo .. "/a.lua")
  end)

  after_each(function()
    vim.ui.open = orig_ui_open
    restore_notify()
    config.apply({})
    vim.cmd("silent! %bwipeout!")
  end)

  it("reports a missing git executable", function()
    config.values.git_path = "/nonexistent/git"
    git_trace.open_pr()
    wait_for_notify()
    assert.equals("[git-trace] git not found. Please install git.", notes[1].msg)
  end)

  it("reports a missing gh executable", function()
    config.values.gh_path = "/nonexistent/gh"
    git_trace.open_pr()
    wait_for_notify()
    assert.equals("[git-trace] gh CLI not found. Install: https://cli.github.com", notes[1].msg)
  end)

  it("reports a default message when git fails without stderr", function()
    config.values.git_path = helpers.fake_executable({ "exit 1" })
    git_trace.open_pr()
    wait_for_notify()
    assert.equals("[git-trace] git blame failed", notes[1].msg)
  end)

  it("warns on a buffer without a name", function()
    vim.cmd.enew()
    git_trace.open_pr()
    wait_for_notify()
    assert.equals("[git-trace] Current buffer is not a file on disk", notes[1].msg)
  end)

  for _, name in ipairs({ "open_pr", "copy_pr_url", "browse_open" }) do
    it(name .. " warns on a buffer that is not a file on disk", function()
      vim.cmd.enew()
      vim.api.nvim_buf_set_name(0, "oil:///some/dir/")
      git_trace[name]()
      wait_for_notify()
      assert.equals("[git-trace] Current buffer is not a file on disk", notes[1].msg)
      assert.equals(vim.log.levels.WARN, notes[1].level)
    end)
  end
end)
