local M = {}

local function path(repo, number, file)
  return ("%s/git-trace/review/%s/%d/%s"):format(
    vim.fn.stdpath("state"),
    vim.fn.sha256(repo:lower()),
    number,
    vim.fn.sha256(file.filename)
  )
end

local function version(file)
  return vim.fn.sha256(vim.json.encode({
    file.sha or "", file.status, file.previous_filename or "", file.patch or "",
  }))
end

function M.has(repo, number, file)
  local marker = path(repo, number, file)
  if not vim.uv.fs_stat(marker) then
    return false
  end
  local ok, lines = pcall(vim.fn.readfile, marker, "", 1)
  return ok and lines[1] == version(file)
end

function M.set(repo, number, file, checked)
  local marker = path(repo, number, file)
  if not checked then
    local ok, err, code = vim.uv.fs_unlink(marker)
    return ok or code == "ENOENT", err
  end
  local ok, err = pcall(function()
    vim.fn.mkdir(vim.fs.dirname(marker), "p", 448)
    local fd, temporary = vim.uv.fs_mkstemp(marker .. ".XXXXXX")
    assert(fd, temporary)
    local contents = version(file) .. "\n"
    local written, write_err = vim.uv.fs_write(fd, contents)
    local closed, close_err = vim.uv.fs_close(fd)
    local renamed, rename_err
    if written == #contents and closed then
      renamed, rename_err = vim.uv.fs_rename(temporary, marker)
    end
    if not renamed then
      vim.uv.fs_unlink(temporary)
      error(write_err or close_err or rename_err or "Incomplete write", 0)
    end
  end)
  return ok, err
end

return M
