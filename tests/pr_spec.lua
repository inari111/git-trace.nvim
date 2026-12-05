local helpers = require("tests.helpers")
local git_trace = require("git-trace")
local github = require("git-trace.provider.github")

-- A clipboard provider that behaves the same on every machine, including CI runners without one.
local clipboard = {}
vim.g.clipboard = {
  name = "test",
  copy = {
    ["+"] = function(lines)
      clipboard["+"] = lines
    end,
    ["*"] = function(lines)
      clipboard["*"] = lines
    end,
  },
  paste = {
    ["+"] = function()
      return clipboard["+"] or {}
    end,
    ["*"] = function()
      return clipboard["*"] or {}
    end,
  },
}

local PR1 = { number = 1, url = "https://github.com/octo/demo/pull/1" }
local PR2 = { number = 2, url = "https://github.com/octo/demo/pull/2" }

describe("PR commands", function()
  local repo
  local orig_find_prs
  local orig_ui_open
  local orig_ui_select
  local found
  local searched
  local opened
  local select_prompt
  local select_labels
  local notes
  local restore_notify

  local function run(command)
    git_trace[command]()
    helpers.wait_for(function()
      return searched ~= nil or #notes > 0
    end)
  end

  before_each(function()
    repo = helpers.make_repo()
    found = { PR1 }
    searched, opened, select_prompt, select_labels = nil, nil, nil, nil
    clipboard["+"] = nil
    orig_find_prs = github.find_prs
    orig_ui_open = vim.ui.open
    orig_ui_select = vim.ui.select
    github.find_prs = function(hash, _, cb)
      searched = hash
      cb(found, nil)
    end
    vim.ui.open = function(url)
      opened = url
    end
    vim.ui.select = function(items, opts, on_choice)
      select_prompt = opts.prompt
      select_labels = vim.tbl_map(opts.format_item, items)
      on_choice(items[2])
    end
    notes, restore_notify = helpers.record_notify()
  end)

  after_each(function()
    github.find_prs = orig_find_prs
    vim.ui.open = orig_ui_open
    vim.ui.select = orig_ui_select
    restore_notify()
    vim.cmd("silent! %bwipeout!")
  end)

  describe("on a committed line", function()
    local hash

    before_each(function()
      hash = helpers.commit_file(repo, "a.lua", { "one" })
      vim.cmd.edit(repo .. "/a.lua")
    end)

    it("open_pr opens the PR of the line's commit", function()
      run("open_pr")
      assert.equals(hash, searched)
      assert.equals(PR1.url, opened)
    end)

    it("open_pr opens the PR picked from several", function()
      found = { PR1, PR2 }
      run("open_pr")
      assert.equals("Select PR to open:", select_prompt)
      assert.same({ "#1 - " .. PR1.url, "#2 - " .. PR2.url }, select_labels)
      assert.equals(PR2.url, opened)
    end)

    it("open_pr shows the URL when no browser can be opened", function()
      vim.ui.open = function()
        return nil, "vim.ui.open: no handler found (tried: xdg-open)"
      end
      run("open_pr")
      assert.same({
        msg = "[git-trace] Could not open the browser (vim.ui.open: no handler found (tried: xdg-open)): " .. PR1.url,
        level = vim.log.levels.ERROR,
      }, notes[1])
    end)

    it("open_pr reports a commit without a PR", function()
      found = {}
      run("open_pr")
      assert.is_nil(opened)
      assert.same(
        { msg = "[git-trace] No PR found for commit " .. hash:sub(1, 8), level = vim.log.levels.INFO },
        notes[1]
      )
    end)

    it("copy_pr_url copies the PR URL", function()
      run("copy_pr_url")
      assert.same({ PR1.url }, clipboard["+"])
      assert.equals("[git-trace] Copied: " .. PR1.url, notes[1].msg)
    end)

    it("copy_pr_url shows the URL when there is no clipboard", function()
      local loaded = vim.g.loaded_clipboard_provider
      -- The clipboard provider sets 1 when it finds no clipboard tool, and has("clipboard") then returns 0.
      vim.g.loaded_clipboard_provider = 1
      run("copy_pr_url")
      vim.g.loaded_clipboard_provider = loaded
      assert.is_nil(clipboard["+"])
      assert.same(
        { msg = "[git-trace] Clipboard not available. PR URL: " .. PR1.url, level = vim.log.levels.WARN },
        notes[1]
      )
    end)

    it("copy_pr_url copies the PR picked from several", function()
      found = { PR1, PR2 }
      run("copy_pr_url")
      assert.equals("Select PR to copy URL:", select_prompt)
      assert.same({ PR2.url }, clipboard["+"])
      assert.equals("[git-trace] Copied: " .. PR2.url, notes[1].msg)
    end)
  end)

  for _, command in ipairs({ "open_pr", "copy_pr_url" }) do
    it(command .. " rejects a remote that is not GitHub", function()
      helpers.commit_file(repo, "a.lua", { "one" })
      helpers.git(repo, "remote", "set-url", "origin", "git@gitlab.com:octo/demo.git")
      vim.cmd.edit(repo .. "/a.lua")
      run(command)
      assert.is_nil(searched)
      assert.same(
        { msg = "[git-trace] Unsupported remote: git@gitlab.com:octo/demo.git", level = vim.log.levels.ERROR },
        notes[1]
      )
    end)
  end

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
      run("open_pr")
      assert.equals(c2, searched)
    end)

    it("reports the unsaved line as uncommitted", function()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      run("open_pr")
      assert.is_nil(searched)
      assert.equals("[git-trace] No commit found for this line (uncommitted change)", notes[1].msg)
    end)
  end)

  it("follows a symlinked file into its repository", function()
    local hash = helpers.commit_file(repo, "a.lua", { "one" })
    vim.cmd.edit(helpers.link_outside(repo .. "/a.lua"))
    run("open_pr")
    assert.equals(hash, searched)
  end)

  it("reports a line of an untracked file as uncommitted", function()
    helpers.commit_file(repo, "a.lua", { "one" })
    vim.fn.writefile({ "new" }, repo .. "/untracked.lua")
    vim.cmd.edit(repo .. "/untracked.lua")
    run("open_pr")
    assert.is_nil(searched)
    assert.same(
      { msg = "[git-trace] No commit found for this line (uncommitted change)", level = vim.log.levels.WARN },
      notes[1]
    )
  end)

  it("keeps CRLF files attributed to their commit while edited", function()
    local c1 = helpers.commit_file(repo, "dos.txt", { "a\r", "b\r" })
    vim.cmd.edit(repo .. "/dos.txt")
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "unsaved" })
    vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- "b"
    run("open_pr")
    assert.equals(c1, searched)
  end)

  it("keeps the last line of a file without a final newline attributed while edited", function()
    local c1 = helpers.commit_file(repo, "noeol.txt", { "x", "y" }, "b")
    vim.cmd.edit(repo .. "/noeol.txt")
    vim.api.nvim_buf_set_lines(0, 0, 0, false, { "unsaved" })
    vim.api.nvim_win_set_cursor(0, { 3, 0 }) -- "y"
    run("open_pr")
    assert.equals(c1, searched)
  end)
end)
