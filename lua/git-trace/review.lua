local api = vim.api
local git = require("git-trace.git")
local provider = require("git-trace.provider")
local diff = require("git-trace.review.diff")
local viewed = require("git-trace.review.viewed")
local worktrees = require("git-trace.review.worktree")

local M = {}
local ns = api.nvim_create_namespace("git-trace-review")
local request = 0
local change_keys = {
  next = { "]c", "<C-j>" },
  previous = { "[c", "<C-k>" },
}

local function notify(message, level)
  vim.notify("[git-trace] " .. message, level or vim.log.levels.ERROR)
end

local function scratch()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  return buf
end

local function write(buf, lines)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

local function map(buf, key, action, desc)
  vim.keymap.set("n", key, action, { buffer = buf, nowait = true, desc = desc })
end

local function display_path(path)
  return (path:gsub("%c", function(char)
    return ("\\x%02x"):format(char:byte())
  end))
end

local function active(session)
  return not session.closed and api.nvim_tabpage_is_valid(session.tab) and api.nvim_win_is_valid(session.right)
end

local function show(session, buf, row, focus)
  if not active(session) then
    return
  end
  api.nvim_win_set_buf(session.right, buf)
  api.nvim_win_set_cursor(session.right, { row or 1, 0 })
  if focus and api.nvim_get_current_tabpage() == session.tab then
    api.nvim_set_current_win(session.right)
  end
end

local function file_label(file, checked)
  local path = display_path(file.filename)
  if type(file.previous_filename) == "string" then
    path = display_path(file.previous_filename) .. " → " .. path
  end
  return ("[%s] %s %s  +%s −%s"):format(
    checked and "x" or " ", file.status, path, file.additions, file.deletions
  )
end

local function show_preview(session, file, message, focus)
  local lines = { display_path(file.filename) }
  if message then
    lines[#lines + 1] = message
  end
  lines[#lines + 1] = ""
  if type(file.patch) == "string" and file.patch ~= "" then
    vim.list_extend(lines, vim.split(file.patch, "\n", { plain = true }))
  else
    lines[#lines + 1] = "No text diff available."
  end
  write(session.preview, lines)
  show(session, session.preview, 1, focus)
end

local function mark_changes(buf, file)
  local added, deleted = diff.changes(file.patch)
  local line_count = api.nvim_buf_line_count(buf)
  local points = {}
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  for _, row in ipairs(added) do
    if row <= line_count then
      points[row] = true
      api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { line_hl_group = "DiffAdd" })
    end
  end
  for _, deletion in ipairs(deleted) do
    local row = math.min(deletion.row, line_count)
    points[row] = true
    local location = deletion.row > line_count and "after" or "before"
    api.nvim_buf_set_extmark(buf, ns, row - 1, 0, {
      virt_text = { { ("−%d lines %s"):format(deletion.count, location), "DiffDelete" } },
      virt_text_pos = "eol",
    })
  end

  local rows = vim.tbl_keys(points)
  table.sort(rows)
  local function next_change()
    local current = api.nvim_win_get_cursor(0)[1]
    for _, row in ipairs(rows) do
      if row > current then
        api.nvim_win_set_cursor(0, { row, 0 })
        break
      end
    end
  end
  local function previous_change()
    local current = api.nvim_win_get_cursor(0)[1]
    for index = #rows, 1, -1 do
      if rows[index] < current then
        api.nvim_win_set_cursor(0, { rows[index], 0 })
        break
      end
    end
  end
  for _, key in ipairs(change_keys.next) do
    map(buf, key, next_change, "Next PR change")
  end
  for _, key in ipairs(change_keys.previous) do
    map(buf, key, previous_change, "Previous PR change")
  end
  return rows[1]
end

local function regular_path(tree, name)
  local root = vim.uv.fs_realpath(tree.path)
  if not root then
    return nil
  end
  for _, part in ipairs(vim.split(name, "/", { plain = true })) do
    if part == "" or part == "." or part == ".." or part:lower() == ".git" then
      return nil
    end
  end

  local path = root .. "/" .. name
  local stat = vim.uv.fs_lstat(path)
  if not stat or stat.type ~= "file" or vim.uv.fs_realpath(path) ~= path then
    return nil
  end
  local fd = vim.uv.fs_open(path, "r", 0)
  if not fd then
    return nil
  end
  local sample = vim.uv.fs_read(fd, 8192, 0)
  vim.uv.fs_close(fd)
  if sample and not sample:find("\0", 1, true) then
    return path
  end
end

local function open_file(session, file)
  local path = regular_path(session.tree, file.filename)
  if not path then
    show_preview(session, file, "No regular text file to open at the PR head.", true)
    return
  end

  local buf = vim.fn.bufadd(path)
  vim.b[buf].git_trace_review = true
  local ok, err = pcall(api.nvim_win_call, session.right, function()
    vim.fn.bufload(buf)
  end)
  if not ok then
    vim.b[buf].git_trace_review = nil
    notify(tostring(err))
    return
  end
  local first = mark_changes(buf, file)
  session.annotated[buf] = true
  show(session, buf, first, true)
  if type(file.patch) ~= "string" or file.patch == "" then
    notify("GitHub did not return a text diff for " .. display_path(file.filename), vim.log.levels.WARN)
  end
end

local function remove_worktree(tree, synchronous)
  local prefix = (vim.uv.fs_realpath(tree.path) or tree.path) .. "/"
  local buffers = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if vim.startswith(api.nvim_buf_get_name(buf), prefix) then
      if vim.bo[buf].modified or (not synchronous and #vim.fn.win_findbuf(buf) > 0) then
        notify("Review worktree kept at " .. tree.path, vim.log.levels.WARN)
        return
      end
      buffers[#buffers + 1] = buf
    end
  end
  worktrees.remove(tree, function(err)
    if err then
      notify("Review worktree kept at " .. tree.path .. " (" .. err .. ")", vim.log.levels.WARN)
    elseif not synchronous then
      for _, buf in ipairs(buffers) do
        if api.nvim_buf_is_valid(buf) and not vim.bo[buf].modified and #vim.fn.win_findbuf(buf) == 0 then
          pcall(api.nvim_buf_delete, buf, {})
        end
      end
    end
  end, synchronous)
end

local function select_file(session, file)
  if file.status == "removed" then
    session.pending = nil
    show_preview(session, file, "Removed from the PR head.", true)
  elseif session.tree then
    open_file(session, file)
  else
    session.pending = file
    show_preview(session, file, "Preparing the PR worktree…", false)
    if session.loading then
      return
    end
    session.loading = true
    worktrees.create(session.root, session.pr, function(tree, err)
      session.loading = false
      if session.closed then
        if tree then
          remove_worktree(tree)
        end
        return
      end
      local selected = session.pending
      session.pending = nil
      if err then
        if selected then
          show_preview(session, selected, "Could not prepare the PR worktree.", false)
        end
        notify(err)
        return
      end
      session.tree = tree
      if not active(session) then
        return
      end
      api.nvim_win_call(session.right, function()
        vim.cmd("tcd " .. vim.fn.fnameescape(tree.path))
      end)
      if selected then
        open_file(session, selected)
      end
    end)
  end
end

local function close_session(session, synchronous)
  if session.closed then
    return
  end
  session.closed = true
  for _, id in ipairs(session.autocmds) do
    pcall(api.nvim_del_autocmd, id)
  end
  for buf in pairs(session.annotated) do
    if api.nvim_buf_is_valid(buf) then
      vim.b[buf].git_trace_review = nil
      api.nvim_buf_clear_namespace(buf, ns, 0, -1)
      for _, keys in pairs(change_keys) do
        for _, key in ipairs(keys) do
          pcall(vim.keymap.del, "n", key, { buffer = buf })
        end
      end
    end
  end
  if not synchronous then
    for _, buf in ipairs({ session.list, session.description, session.preview }) do
      pcall(api.nvim_buf_delete, buf, {})
    end
  end
  if session.tree then
    remove_worktree(session.tree, synchronous)
  end
end

local function open_review(root, repo, pr)
  vim.cmd.tabnew()
  local session = {
    root = root, pr = pr, tab = api.nvim_get_current_tabpage(), right = api.nvim_get_current_win(),
    list = scratch(), description = scratch(), preview = scratch(), autocmds = {}, annotated = {},
  }
  vim.bo[session.description].filetype = "markdown"
  vim.bo[session.preview].filetype = "diff"
  local body = type(pr.body) == "string" and pr.body ~= "" and pr.body or "No description."
  local details = { ("# #%d %s"):format(pr.number, pr.title), "" }
  vim.list_extend(details, vim.split(body, "\n", { plain = true }))
  write(session.description, details)
  show(session, session.description)

  vim.cmd("leftabove 48vsplit")
  api.nvim_win_set_buf(0, session.list)
  vim.wo.number = false
  vim.wo.relativenumber = false
  vim.wo.wrap = true
  vim.wo.linebreak = true
  local lines = {
    "Files changed",
    "<CR> Open   p Diff   d Description",
    "v Viewed   q Close",
    "<C-j> Next change   <C-k> Prev change",
    "",
  }
  if pr.partial then
    lines[#lines + 1] = "GitHub returned only part of the changed file list."
  elseif #pr.files == 0 then
    lines[#lines + 1] = "No changed files."
  end
  local files_by_row = {}
  local first_row = #lines + 1
  for _, file in ipairs(pr.files) do
    files_by_row[#lines + 1] = file
    lines[#lines + 1] = file_label(file, viewed.has(repo, pr.number, file))
  end
  write(session.list, lines)
  if #pr.files > 0 then
    api.nvim_win_set_cursor(0, { first_row, 0 })
  end

  local function on_file(action)
    return function()
      local row = api.nvim_win_get_cursor(0)[1]
      local file = files_by_row[row]
      if file and active(session) then
        action(file, row)
      end
    end
  end
  map(session.list, "<CR>", on_file(function(file)
    select_file(session, file)
  end), "Open PR file")
  map(session.list, "p", on_file(function(file)
    session.pending = nil
    show_preview(session, file)
  end), "Preview PR diff")
  map(session.list, "d", function()
    session.pending = nil
    show(session, session.description)
  end, "Show PR description")
  map(session.list, "v", on_file(function(file, row)
    local checked = not viewed.has(repo, pr.number, file)
    local ok, err = viewed.set(repo, pr.number, file, checked)
    if not ok then
      notify("Could not save Viewed: " .. tostring(err))
      return
    end
    lines[row] = file_label(file, checked)
    write(session.list, lines)
    api.nvim_win_set_cursor(0, { row, 0 })
  end), "Toggle Viewed")
  map(session.list, "q", function()
    local tab = api.nvim_tabpage_get_number(session.tab)
    if #api.nvim_list_tabpages() == 1 then
      vim.cmd.tabnew()
      vim.cmd("tcd " .. vim.fn.fnameescape(session.root))
    end
    vim.cmd("hide tabclose " .. tab)
  end, "Close PR review")

  session.autocmds = {
    api.nvim_create_autocmd("TabClosed", {
      callback = function()
        vim.schedule(function()
          if not api.nvim_tabpage_is_valid(session.tab) then
            close_session(session)
          end
        end)
      end,
    }),
    api.nvim_create_autocmd("VimLeavePre", {
      callback = function()
        close_session(session, true)
      end,
    }),
  }
end

function M.start(state)
  state = state == "" and "open" or state
  if state ~= "open" and state ~= "merged" and state ~= "all" then
    notify("Usage: :GitTraceReview [open|merged|all]")
    return
  end
  request = request + 1
  local id = request
  local name = api.nvim_buf_get_name(0)
  local path = vim.bo.buftype == "" and vim.uv.fs_realpath(name) or nil
  local dir = path and vim.fs.dirname(path) or vim.fn.getcwd()

  git.repo_root(dir, function(root, root_err)
    if id ~= request or root_err then
      if root_err and id == request then
        notify(root_err)
      end
      return
    end
    git.remote_url(root, function(remote, remote_err)
      if id ~= request then
        return
      end
      if remote_err then
        notify(remote_err)
        return
      end
      local github = provider.resolve(remote)
      local repo = github and github.parse_owner_repo(remote)
      if not repo then
        notify("Unsupported remote: " .. remote)
        return
      end
      github.list_review_prs(repo, root, state, function(prs, err)
        if id ~= request then
          return
        end
        if err or #prs == 0 then
          notify(err or "No pull requests found", err and vim.log.levels.ERROR or vim.log.levels.INFO)
          return
        end
        vim.ui.select(prs, {
          prompt = "Review pull request",
          format_item = function(pr)
            return ("#%d %s  [%s]"):format(pr.number, pr.title, pr.isDraft and "DRAFT" or pr.state)
          end,
        }, function(selected)
          if not selected or id ~= request then
            return
          end
          github.load_review(repo, root, selected.number, function(pr, load_err)
            if id ~= request then
              return
            end
            if load_err then
              notify(load_err)
            else
              open_review(root, repo, pr)
            end
          end)
        end)
      end)
    end)
  end)
end

return M
