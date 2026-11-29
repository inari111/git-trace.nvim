local config = require("git-trace.config")
local git = require("git-trace.git")
local provider_resolver = require("git-trace.provider")

local M = {}

---@param msg string
---@param level integer
local function notify(msg, level)
  vim.notify("[git-trace] " .. msg, level)
end

local LINE_ENDINGS = { unix = "\n", dos = "\r\n", mac = "\r" }

---Return the current buffer's text when it has unsaved edits, otherwise nil.
---Blaming the file on disk would misattribute lines that the edits have shifted.
---The text is joined the way Neovim writes it ('fileformat', 'eol'), because git
---treats every line of a CRLF file, or the last line of a file without a final
---newline, as changed when the line endings differ.
---@return string|nil
local function unsaved_contents()
  if not vim.bo.modified then
    return nil
  end
  local eol = LINE_ENDINGS[vim.bo.fileformat]
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), eol)
  return vim.bo.eol and text .. eol or text
end

---Return the real path of the current buffer's file, or nil after warning when the buffer is not a file on disk.
---git runs in the file's directory, which does not exist for buffers such as oil:// or fugitive://,
---and is outside the repository when the file is a symlink into it.
---@return string|nil
local function current_file()
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  if not file then
    notify("Current buffer is not a file on disk", vim.log.levels.WARN)
    return nil
  end
  return file
end

---@param opts? table
function M.setup(opts)
  config.apply(opts)

  vim.api.nvim_create_user_command("GitTracePR", function()
    M.open_pr()
  end, { force = true, desc = "Open PR for current line in browser" })

  vim.api.nvim_create_user_command("GitTracePRCopy", function()
    M.copy_pr_url()
  end, { force = true, desc = "Copy PR URL for current line" })

  vim.api.nvim_create_user_command("GitTraceOpen", function(cmd_opts)
    M.browse_open(cmd_opts)
  end, { force = true, range = true, desc = "Open file/selection on GitHub" })
end

---Open `url` in the browser, or show it when Neovim has no way to open it (e.g. over SSH).
---@param url string
local function open_url(url)
  local _, err = vim.ui.open(url)
  if err then
    notify(("Could not open the browser (%s): %s"):format(err, url), vim.log.levels.ERROR)
  end
end

---Resolve the hosting provider from the origin remote and pass it to `on_provider`.
---@param dir string directory inside the repository
---@param on_provider fun(provider: GitTraceProvider, remote_url: string)
local function with_provider(dir, on_provider)
  git.remote_url(dir, function(remote_url, err)
    if err then
      notify(err, vim.log.levels.ERROR)
      return
    end
    local provider = provider_resolver.resolve(remote_url)
    if not provider then
      notify("Unsupported remote: " .. remote_url, vim.log.levels.ERROR)
      return
    end
    on_provider(provider, remote_url)
  end)
end

---Find the PR that introduced the cursor line and pass its URL to `on_url`.
---When the line's commit is in several PRs, the user picks one.
---@param prompt string prompt for picking among several PRs
---@param on_url fun(url: string)
local function with_pr_url(prompt, on_url)
  local file = current_file()
  if not file then
    return
  end
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local dir = vim.fn.fnamemodify(file, ":h")

  git.blame_line(file, line, unsaved_contents(), function(hash, err)
    if err then
      notify(err, vim.log.levels.ERROR)
      return
    end
    if not hash then
      notify("No commit found for this line (uncommitted change)", vim.log.levels.WARN)
      return
    end

    with_provider(dir, function(provider)
      provider.find_prs(hash, dir, function(prs, pr_err)
        if pr_err then
          notify(pr_err, vim.log.levels.ERROR)
          return
        end
        if not prs or #prs == 0 then
          notify("No PR found for commit " .. hash:sub(1, 8), vim.log.levels.INFO)
          return
        end

        if #prs == 1 then
          on_url(prs[1].url)
          return
        end
        vim.ui.select(prs, {
          prompt = prompt,
          format_item = function(pr)
            return ("#%d - %s"):format(pr.number, pr.url)
          end,
        }, function(selected)
          if selected then
            on_url(selected.url)
          end
        end)
      end)
    end)
  end)
end

---Open PR for the current cursor line.
function M.open_pr()
  with_pr_url("Select PR to open:", open_url)
end

---Copy PR URL for the current cursor line to clipboard.
function M.copy_pr_url()
  with_pr_url("Select PR to copy URL:", function(url)
    if vim.fn.has("clipboard") == 0 then
      notify("Clipboard not available. PR URL: " .. url, vim.log.levels.WARN)
      return
    end
    vim.fn.setreg("+", url)
    notify("Copied: " .. url, vim.log.levels.INFO)
  end)
end

---Open current file or visual selection on GitHub.
---@param cmd_opts? table command options from nvim_create_user_command
function M.browse_open(cmd_opts)
  local file = current_file()
  if not file then
    return
  end

  local start_line = nil
  local end_line = nil

  if cmd_opts and cmd_opts.range == 2 then
    start_line = cmd_opts.line1
    end_line = cmd_opts.line2
  else
    start_line = vim.api.nvim_win_get_cursor(0)[1]
  end

  local dir = vim.fn.fnamemodify(file, ":h")

  git.repo_root(dir, function(root, root_err)
    if root_err or not root then
      notify(root_err or "Not a git repository", vim.log.levels.ERROR)
      return
    end

    local rel_path = file:sub(#root + 2)

    with_provider(dir, function(provider, remote_url)
      git.head_hash(dir, function(hash, hash_err)
        if hash_err or not hash then
          notify(hash_err or "Failed to get HEAD", vim.log.levels.ERROR)
          return
        end

        local url = provider.build_file_url(remote_url, hash, rel_path, start_line, end_line)
        if not url then
          notify("Failed to build URL", vim.log.levels.ERROR)
          return
        end

        open_url(url)
      end)
    end)
  end)
end

return M
