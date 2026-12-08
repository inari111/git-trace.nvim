local api = vim.api
local config = require("git-trace.config")
local helpers = require("tests.helpers")
local plugin_root = vim.uv.cwd()

local function press(key)
  api.nvim_feedkeys(api.nvim_replace_termcodes(key, true, false, true), "xt", false)
end

local function lines(buf)
  return api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe("GitTraceReview", function()
  local repo, origin, fork, base, head, original_tab, original_buf
  local list, right, review_tab, gh_dir
  local files, notes, restore_notify, original_select, cache_home, state_home

  local function response(name, value)
    vim.fn.writefile({ vim.json.encode(value) }, gh_dir .. "/" .. name)
  end

  local function open_review(state)
    response("views", 0)
    vim.cmd("GitTraceReview " .. (state or ""))
    helpers.wait_for(function()
      return #api.nvim_list_tabpages() > 1 or #notes > 0
    end)
    review_tab = api.nvim_get_current_tabpage()
    assert.is_not.equal(original_tab, review_tab, vim.inspect(notes))
    local left = api.nvim_get_current_win()
    list = api.nvim_win_get_buf(left)
    for _, win in ipairs(api.nvim_tabpage_list_wins(review_tab)) do
      if win ~= left then
        right = win
      end
    end
    assert.is_not_nil(right)
  end

  local function choose(filename, key)
    local win = vim.fn.bufwinid(list)
    api.nvim_set_current_win(win)
    for row, line in ipairs(lines(list)) do
      if line:find(filename .. "  +", 1, true) then
        api.nvim_win_set_cursor(win, { row, 0 })
        press(key)
        return
      end
    end
    error("Missing review file " .. filename)
  end

  local function open_file(filename)
    choose(filename, "<CR>")
    helpers.wait_for(function()
      return vim.fs.basename(api.nvim_buf_get_name(0)) == filename
    end)
    return vim.fs.dirname(api.nvim_buf_get_name(0))
  end

  local function run_child(actions)
    response("views", 0)
    local script = gh_dir .. "/restart.lua"
    vim.fn.writefile(vim.list_extend({
      ("vim.opt.rtp:append(%q)"):format(plugin_root),
      "vim.cmd('runtime plugin/git-trace.lua')",
      ("require('git-trace').setup({ gh_path = %q, git_path = %q })"):format(config.values.gh_path, config.values.git_path),
      "vim.ui.select = function(items, _, accept) accept(items[1]) end",
      ("vim.cmd.edit(%q)"):format(repo .. "/original.lua"),
      "vim.cmd.GitTraceReview()",
      "assert(vim.wait(5000, function() return #vim.api.nvim_list_tabpages() == 2 end))",
    }, actions), script)
    local result = vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", script },
      { cwd = plugin_root, text = true }):wait(12000)
    assert.equals(0, result.code, (result.stdout or "") .. (result.stderr or ""))
  end

  before_each(function()
    cache_home, state_home = vim.env.XDG_CACHE_HOME, vim.env.XDG_STATE_HOME
    local data = vim.fn.tempname()
    vim.fn.mkdir(data, "p")
    vim.env.XDG_CACHE_HOME, vim.env.XDG_STATE_HOME = data .. "/cache", data .. "/state"
    gh_dir = data
    repo = helpers.make_repo()
    vim.fn.writefile({ "delete me" }, repo .. "/removed.lua")
    vim.fn.writefile({ "rename me" }, repo .. "/old.lua")
    base = helpers.commit_file(repo, "original.lua", { "original" })

    origin = data .. "/origin.git"
    fork = data .. "/fork"
    helpers.git(repo, "clone", "-q", "--bare", repo, origin)
    helpers.git(repo, "clone", "-q", origin, fork)
    helpers.git(fork, "rm", "removed.lua")
    helpers.git(fork, "mv", "old.lua", "new name.lua")
    vim.fn.writefile({ "no patch" }, fork .. "/no-patch.lua")
    vim.fn.writefile({ "replacement", "extra line" }, fork .. "/original.lua")
    head = helpers.commit_file(fork, "added.lua", { "first", "second" })
    helpers.git(fork, "push", "-q", "origin", "HEAD:refs/pull/7/head")

    local function file(filename, status, patch, previous)
      return {
        filename = filename, status = status, patch = patch, previous_filename = previous,
        sha = "blob-" .. filename, additions = patch and 1 or 0, deletions = status == "removed" and 1 or 0,
      }
    end
    files = {
      { file("added.lua", "added", "@@ -0,0 +1,2 @@\n+first\n+second"),
        file("removed.lua", "removed", "@@ -1 +0,0 @@\n-delete me") },
      { file("new name.lua", "renamed", nil, "old.lua"), file("no-patch.lua", "added", vim.NIL),
        file("original.lua", "modified", "@@ -1 +1,2 @@\n-original\n+replacement\n+extra line") },
    }
    local details = { number = 7, title = "Fork change", body = "Review description",
      headRefOid = head, baseRefOid = base, changedFiles = 5 }
    response("pr-list", { { number = 7, title = details.title, state = "OPEN" } })
    response("details", details)
    response("current", details)
    response("files", files)
    response("views", 0)
    config.apply({
      gh_path = helpers.fake_executable({
        "data=" .. vim.fn.shellescape(data),
        'case "$1 $2" in',
        '  "pr list") [ "$3 $4 $5 $7 $8" = "--repo github.com/octo/demo --state --limit 100" ] || exit 2',
        '    printf "%s" "$6" > "$data/state-arg"; cat "$data/pr-list" ;;',
        '  "pr view") [ "$3" = 7 ] || exit 2',
        '    if [ "$(cat "$data/views")" = 0 ]; then',
        '      printf 1 > "$data/views"; cat "$data/details"',
        '    else cat "$data/current"; fi ;;',
        '  "api --hostname")',
        '    [ "$3 $4 $5 $6" = "github.com --paginate --slurp repos/octo/demo/pulls/7/files?per_page=100" ] || exit 2',
        '    if [ -f "$data/api-error" ]; then cat "$data/api-error" >&2; exit 1; fi',
        '    cat "$data/files" ;;',
        '  *) exit 2 ;;',
        'esac',
      }),
      git_path = helpers.fake_executable({
        'if [ "$3" = fetch ]; then',
        "  exec git -c " .. vim.fn.shellescape("url." .. origin .. ".insteadOf=git@github.com:octo/demo.git") .. ' "$@"',
        "fi",
        'exec git "$@"',
      }),
    })
    notes, restore_notify = helpers.record_notify()
    original_select = vim.ui.select
    vim.ui.select = function(items, opts, accept)
      assert.equals("#7 Fork change  [OPEN]", opts.format_item(items[1]))
      accept(items[1])
    end
    vim.cmd.edit(repo .. "/original.lua")
    original_tab, original_buf = api.nvim_get_current_tabpage(), api.nvim_get_current_buf()
    vim.cmd("runtime plugin/git-trace.lua")
  end)

  after_each(function()
    vim.cmd("silent! tabonly!")
    vim.cmd("silent! %bwipeout!")
    vim.ui.select = original_select
    restore_notify()
    config.apply()
    vim.env.XDG_CACHE_HOME, vim.env.XDG_STATE_HOME = cache_home, state_home
  end)

  it("opens the fork head, shows changes and preserves the original branch and unsaved buffer", function()
    local branch = helpers.git(repo, "symbolic-ref", "HEAD")
    api.nvim_buf_set_lines(original_buf, 0, 1, false, { "unsaved" })
    local original_cwd = vim.fn.getcwd()
    open_review()
    api.nvim_win_set_width(0, 24)
    assert.is_true(api.nvim_win_text_height(0, { start_row = 0, end_row = 3 }).all > 4)
    assert.same({
      "Files changed",
      "<CR> Open   p Diff   d Description",
      "v Viewed   q Close",
      "<C-j> Next change   <C-k> Prev change",
    }, api.nvim_buf_get_lines(list, 0, 4, false))
    assert.same({ "open" }, vim.fn.readfile(gh_dir .. "/state-arg"))
    assert.same({ "# #7 Fork change", "", "Review description" }, lines(api.nvim_win_get_buf(right)))
    choose("removed.lua", "p")
    assert.equals("-delete me", lines(api.nvim_win_get_buf(right))[4])
    choose("removed.lua", "<CR>")
    assert.equals("Removed from the PR head.", lines(api.nvim_win_get_buf(right))[2])
    choose("removed.lua", "d")
    assert.equals("Review description", lines(api.nvim_win_get_buf(right))[3])
    assert.matches("old.lua → new name.lua", table.concat(lines(list), "\n"), 1, true)

    local tree = open_file("added.lua")
    assert.equals(head, helpers.git(tree, "rev-parse", "HEAD"))
    assert.equals(tree, vim.fn.getcwd())
    assert.is_true(vim.b.git_trace_review)
    assert.same({ "first", "second" }, lines(0))
    press("]c")
    assert.equals(2, api.nvim_win_get_cursor(0)[1])
    press("[c")
    assert.equals(1, api.nvim_win_get_cursor(0)[1])
    press("<C-j>")
    assert.equals(2, api.nvim_win_get_cursor(0)[1])
    press("<C-k>")
    assert.equals(1, api.nvim_win_get_cursor(0)[1])
    open_file("original.lua")
    assert.same({ "replacement", "extra line" }, lines(0))
    local ns = api.nvim_get_namespaces()["git-trace-review"]
    local marks = api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    assert.is_true(vim.iter(marks):any(function(mark)
      return mark[2] == 0 and mark[4].virt_text and mark[4].virt_text[1][1] == "−1 lines before"
    end))
    open_file("new name.lua")
    assert.same({ "rename me" }, lines(0))
    open_file("no-patch.lua")
    assert.same({ "no patch" }, lines(0))
    assert.matches("GitHub did not return a text diff", notes[#notes].msg, 1, true)
    choose("added.lua", "q")
    helpers.wait_for(function() return not vim.uv.fs_stat(tree) end)
    assert.equals(original_tab, api.nvim_get_current_tabpage())
    assert.equals(original_cwd, vim.fn.getcwd())
    assert.same({ "unsaved" }, lines(original_buf))
    assert.is_true(vim.bo[original_buf].modified)
    assert.equals(branch, helpers.git(repo, "symbolic-ref", "HEAD"))
    assert.equals(base, helpers.git(repo, "rev-parse", "HEAD"))
    assert.equals("", helpers.git(repo, "for-each-ref", "refs/git-trace"))
  end)

  it("reports a PR changed during the API requests and a failed file request", function()
    response("current", { headRefOid = base, baseRefOid = base })
    vim.cmd.GitTraceReview("merged")
    helpers.wait_for(function() return #notes == 1 end)
    assert.matches("PR changed while loading", notes[1].msg, 1, true)
    assert.same({ "merged" }, vim.fn.readfile(gh_dir .. "/state-arg"))
    assert.equals(original_tab, api.nvim_get_current_tabpage())

    vim.fn.writefile({ "PR files request failed" }, gh_dir .. "/api-error")
    response("views", 0)
    vim.cmd.GitTraceReview("all")
    helpers.wait_for(function() return #notes == 2 end)
    assert.matches("PR files request failed", notes[2].msg, 1, true)
    assert.same({ "all" }, vim.fn.readfile(gh_dir .. "/state-arg"))
    assert.equals(original_tab, api.nvim_get_current_tabpage())
  end)

  it("rejects a changed or missing PR head at fetch time", function()
    open_review()
    helpers.git(repo, "--git-dir=" .. origin, "update-ref", "refs/pull/7/head", base)
    choose("added.lua", "<CR>")
    helpers.wait_for(function() return #notes == 1 end)
    assert.matches("PR head changed", notes[1].msg, 1, true)
    assert.equals("", helpers.git(repo, "for-each-ref", "refs/git-trace"))
    helpers.git(repo, "--git-dir=" .. origin, "update-ref", "-d", "refs/pull/7/head")
    choose("added.lua", "<CR>")
    helpers.wait_for(function() return #notes == 2 end)
    assert.equals("Could not prepare the PR worktree.", lines(api.nvim_win_get_buf(right))[2])
    assert.equals(1, #vim.split(helpers.git(repo, "worktree", "list"), "\n"))
  end)

  it("uses the review worktree as the LSP root for definition jumps", function()
    vim.fn.writefile({ "module example.com/review", "", "go 1.22" }, fork .. "/go.mod")
    vim.fn.writefile({ "package review", "", "func target() {}" }, fork .. "/target.go")
    local go_lines = { "package review", "", "func source() { target() }" }
    local go_head = helpers.commit_file(fork, "source.go", go_lines)
    helpers.git(fork, "push", "-q", "origin", "HEAD:refs/pull/7/head")
    local details = { number = 7, title = "Fork change", headRefOid = go_head, baseRefOid = base, changedFiles = 1 }
    response("details", details)
    response("current", details)
    response("files", { { {
      filename = "source.go", status = "added", additions = 3, deletions = 0,
      patch = "@@ -0,0 +1,3 @@\n+" .. table.concat(go_lines, "\n+"),
    } } })
    local autocmd = api.nvim_create_autocmd("FileType", {
      pattern = "go",
      once = true,
      callback = function(event)
        local root = vim.fn.getcwd()
        vim.lsp.start({
          name = "review-test",
          root_dir = root,
          cmd = function(dispatch)
            return {
              request = function(method, _, reply)
                local result
                if method == "initialize" then
                  result = { capabilities = { definitionProvider = true } }
                elseif method == "textDocument/definition" then
                  result = { uri = vim.uri_from_fname(root .. "/target.go"),
                    range = { start = { line = 2, character = 5 }, ["end"] = { line = 2, character = 11 } } }
                end
                vim.schedule(function() reply(nil, result) end)
                return true, 1
              end,
              notify = function(method)
                if method == "exit" then
                  dispatch.on_exit(0, 0)
                end
                return true
              end,
              is_closing = function() return false end,
              terminate = function() dispatch.on_exit(0, 0) end,
            }
          end,
        }, { bufnr = event.buf })
      end,
    })
    open_review()
    local tree = open_file("source.go")
    helpers.wait_for(function() return #vim.lsp.get_clients({ bufnr = 0 }) == 1 end)
    local client = vim.lsp.get_clients({ bufnr = 0 })[1]
    assert.equals(tree, client.config.root_dir)
    api.nvim_win_set_cursor(0, { 3, 16 })
    vim.lsp.buf.definition()
    helpers.wait_for(function() return api.nvim_buf_get_name(0) == tree .. "/target.go" end)
    assert.equals(3, api.nvim_win_get_cursor(0)[1])
    client:stop(true)
    pcall(api.nvim_del_autocmd, autocmd)
    choose("source.go", "q")
    helpers.wait_for(function() return not vim.uv.fs_stat(tree) end)
  end)

  it("cleans up after direct tab close and after closing the source tab first", function()
    open_review()
    local tree = open_file("added.lua")
    vim.cmd.tabclose()
    helpers.wait_for(function() return not vim.uv.fs_stat(tree) end)
    open_review()
    tree = open_file("added.lua")
    vim.cmd("tabclose " .. api.nvim_tabpage_get_number(original_tab))
    choose("added.lua", "q")
    helpers.wait_for(function() return not vim.uv.fs_stat(tree) end)
    assert.is_false(api.nvim_tabpage_is_valid(review_tab))
    assert.equals(repo, vim.fn.getcwd())
    vim.cmd.tcd(vim.fn.fnameescape(vim.fn.getcwd(-1)))
  end)

  for _, dirty in ipairs({ "unsaved", "edited", "untracked" }) do
    it("preserves the worktree when it has " .. dirty .. " changes", function()
      open_review()
      local tree = open_file("added.lua")
      if dirty == "unsaved" then
        api.nvim_buf_set_lines(0, 0, 1, false, { "keep me" })
      elseif dirty == "edited" then
        vim.fn.writefile({ "keep me", "second" }, tree .. "/added.lua")
      else
        vim.fn.writefile({ "keep me" }, tree .. "/untracked.lua")
      end
      local buf = api.nvim_get_current_buf()
      choose("added.lua", "q")
      helpers.wait_for(function() return #notes == 1 end)
      assert.matches("Review worktree kept at ", notes[1].msg, 1, true)
      if dirty == "unsaved" then
        assert.same({ "keep me", "second" }, lines(buf))
        assert.is_true(vim.bo[buf].modified)
        assert.is_nil(vim.b[buf].git_trace_review)
        api.nvim_buf_call(buf, function()
          assert.equals("", vim.fn.maparg("<C-j>", "n"))
          assert.equals("", vim.fn.maparg("<C-k>", "n"))
        end)
      else
        local path = dirty == "edited" and "/added.lua" or "/untracked.lua"
        assert.equals("keep me", vim.fn.readfile(tree .. path)[1])
      end
      api.nvim_buf_delete(buf, { force = true })
      helpers.git(repo, "worktree", "remove", "--force", tree)
    end)
  end

  it("restores Viewed on restart, resets changed diffs and cleans up on exit", function()
    open_review()
    local mkstemp = vim.uv.fs_mkstemp
    vim.uv.fs_mkstemp = function() return nil, "test write failed" end
    local ok, err = pcall(choose, "added.lua", "v")
    vim.uv.fs_mkstemp = mkstemp
    assert(ok, err)
    assert.matches("Could not save Viewed", notes[1].msg, 1, true)
    local first_file = api.nvim_win_get_cursor(0)[1]
    assert.matches("[ ] added added.lua", lines(list)[first_file], 1, true)
    choose("added.lua", "v")
    choose("removed.lua", "v")
    assert.matches("[x] added added.lua", lines(list)[first_file], 1, true)
    choose("added.lua", "q")

    files[1][2].patch = "@@ -1 +0,0 @@\n-new deleted content"
    response("files", files)
    run_child({
      "local rows = vim.api.nvim_buf_get_lines(0, 0, -1, false)",
      "local first_file = vim.api.nvim_win_get_cursor(0)[1]",
      "assert(rows[first_file]:find('[x] added added.lua', 1, true), rows[first_file])",
      "assert(rows[first_file + 1]:find('[ ] removed removed.lua', 1, true), rows[first_file + 1])",
      "vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'xt', false)",
      "assert(vim.wait(5000, function() return vim.fs.basename(vim.api.nvim_buf_get_name(0)) == 'added.lua' end))",
      ("vim.fn.writefile({ vim.fn.getcwd() }, %q)"):format(gh_dir .. "/tree-path"),
      "vim.cmd.qa()",
    })
    local tree = vim.fn.readfile(gh_dir .. "/tree-path")[1]
    assert.is_nil(vim.uv.fs_stat(tree))
    assert.equals(1, #vim.split(helpers.git(repo, "worktree", "list"), "\n"))
  end)

  it("cleans up when Neovim exits during worktree creation", function()
    local ready = gh_dir .. "/checkout-ready"
    config.values.git_path = helpers.fake_executable({
      'if [ "$7 $8" = "worktree add" ]; then',
      "  " .. vim.fn.shellescape(config.values.git_path) .. ' "$@" || exit $?',
      '  printf "%s" "${10}" > ' .. vim.fn.shellescape(ready),
      "  sleep 1",
      "  exit 0",
      "fi",
      "exec " .. vim.fn.shellescape(config.values.git_path) .. ' "$@"',
    })
    run_child({
      "vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'xt', false)",
      ("assert(vim.wait(5000, function() return vim.uv.fs_stat(%q) end))"):format(ready),
      "vim.cmd.qa()",
    })
    assert.is_nil(vim.uv.fs_stat(vim.fn.readfile(ready)[1]))
    assert.equals("", helpers.git(repo, "for-each-ref", "refs/git-trace"))
    assert.equals(1, #vim.split(helpers.git(repo, "worktree", "list"), "\n"))
  end)
end)
