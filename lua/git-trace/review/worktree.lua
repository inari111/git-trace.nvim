local config = require("git-trace.config")
local system = require("git-trace.system")

local M = {}

local function argv(args)
  return vim.list_extend({ config.values.git_path, "-c", "core.hooksPath=/dev/null" }, args)
end

local function run(root, args, callback)
  return system.run(argv(args), {
    cwd = root,
    missing = "git not found. Please install git.",
    failed = "git " .. args[1] .. " failed",
  }, callback)
end

function M.create(root, pr, callback)
  local cache = vim.fn.stdpath("cache") .. "/git-trace"
  local ok, folder, err = pcall(function()
    vim.fn.mkdir(cache, "p", 448)
    return vim.uv.fs_mkdtemp(cache .. "/review-XXXXXX")
  end)
  if not ok or not folder then
    callback(nil, tostring(ok and err or folder))
    return
  end
  local tree = { root = root, folder = folder, path = folder .. "/tree" }
  local ref = "refs/git-trace/" .. vim.fs.basename(folder)
  local fetch, exiting, finished
  local leave = vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      exiting = true
      if fetch and not fetch:is_closing() then
        pcall(fetch.kill, fetch, 15)
      end
      local cleaned_up = vim.wait(2000, function() return finished end)
      if not cleaned_up then
        vim.notify("[git-trace] Review worktree cleanup timed out at " .. folder, vim.log.levels.WARN)
      end
    end,
  })

  local function finish(create_err)
    finished = true
    vim.api.nvim_del_autocmd(leave)
    if create_err then
      vim.uv.fs_rmdir(folder)
      callback(nil, create_err)
    elseif exiting then
      M.remove(tree, function(remove_err)
        if remove_err then
          vim.notify("[git-trace] Review worktree kept at " .. tree.path .. " (" .. remove_err .. ")", vim.log.levels.WARN)
        end
      end, true)
    else
      callback(tree)
    end
  end

  local function release(create_err)
    run(root, { "update-ref", "-d", ref }, function(_, ref_err)
      if ref_err then
        vim.notify("[git-trace] Could not remove temporary ref " .. ref .. ": " .. ref_err, vim.log.levels.WARN)
      end
      finish(create_err)
    end)
  end

  fetch = run(root, {
    "fetch", "--no-tags", "--no-write-fetch-head", "--no-recurse-submodules", "origin",
    ("refs/pull/%d/head:%s"):format(pr.number, ref),
  }, function(_, fetch_err)
    fetch = nil
    if fetch_err or exiting then
      release(fetch_err or "Review worktree creation cancelled")
      return
    end
    run(root, { "rev-parse", ref }, function(sha, revision_err)
      if exiting then
        release("Review worktree creation cancelled")
        return
      end

      if revision_err or vim.trim(sha) ~= pr.headRefOid then
        release(revision_err or "PR head changed. Run :GitTraceReview again.")
        return
      end
      run(root, {
        "-c", "core.sparseCheckout=false", "-c", "submodule.recurse=false",
        "worktree", "add", "--detach", tree.path, pr.headRefOid,
      }, function(_, add_err)
        release(add_err)
      end)
    end)
  end)
end

function M.remove(tree, callback, synchronous)
  local args = { "worktree", "remove", tree.path }
  local function finish(_, err)
    if not err then
      vim.uv.fs_rmdir(tree.folder)
    end
    callback(err)
  end

  if synchronous then
    local ok, result = pcall(function()
      return vim.system(argv(args), { cwd = tree.root, text = true }):wait(2000)
    end)
    local err
    if not ok then
      err = tostring(result)
    elseif result.code ~= 0 then
      err = vim.trim(result.stderr or "")
      if err == "" then
        err = "git worktree remove failed"
      end
    end
    finish(nil, err)
  else
    run(tree.root, args, finish)
  end
end

return M
