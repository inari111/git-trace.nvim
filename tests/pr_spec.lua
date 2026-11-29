local helpers = require("tests.helpers")
local git_trace = require("git-trace")
local github = require("git-trace.provider.github")

describe("open_pr", function()
  local repo
  local orig_find_prs
  local orig_ui_open
  local searched
  local notes
  local restore_notify

  local function run_open_pr()
    git_trace.open_pr()
    helpers.wait_for(function()
      return searched ~= nil or #notes > 0
    end)
  end

  before_each(function()
    repo = helpers.make_repo()
    searched = nil
    orig_find_prs = github.find_prs
    orig_ui_open = vim.ui.open
    github.find_prs = function(hash, _, cb)
      searched = hash
      cb({ { number = 1, url = "https://github.com/octo/demo/pull/1" } }, nil)
    end
    vim.ui.open = function() end
    notes, restore_notify = helpers.record_notify()
  end)

  after_each(function()
    github.find_prs = orig_find_prs
    vim.ui.open = orig_ui_open
    restore_notify()
    vim.cmd("silent! %bwipeout!")
  end)

  describe("with an unsaved line above the cursor", function()
    local c2

    before_each(function()
      helpers.commit_file(repo, "a.lua", { "one", "two", "three" })
      c2 = helpers.commit_file(repo, "a.lua", { "one", "TWO", "three", "four" })
      vim.cmd.edit(repo .. "/a.lua")
      vim.api.nvim_buf_set_lines(0, 0, 0, false, { "unsaved" })
    end)

    it("searches the commit that wrote the line under the cursor", function()
      vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- "TWO"
      run_open_pr()
      assert.equals(c2, searched)
    end)

    it("reports the unsaved line as uncommitted", function()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      run_open_pr()
      assert.is_nil(searched)
      assert.equals("[git-trace] No commit found for this line (uncommitted change)", notes[1].msg)
    end)
  end)

  it("keeps CRLF files attributed to their commit while edited", function()
    local c1 = helpers.commit_file(repo, "dos.txt", { "a\r", "b\r" })
    vim.cmd.edit(repo .. "/dos.txt")
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "unsaved" })
    vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- "b"
    run_open_pr()
    assert.equals(c1, searched)
  end)

  it("keeps the last line of a file without a final newline attributed while edited", function()
    local c1 = helpers.commit_file(repo, "noeol.txt", { "x", "y" }, "b")
    vim.cmd.edit(repo .. "/noeol.txt")
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "unsaved" })
    vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- "y"
    run_open_pr()
    assert.equals(c1, searched)
  end)
end)
