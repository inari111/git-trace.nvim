local config = require("git-trace.config")
local system = require("git-trace.system")

local M = {}

-- gh exits with 4 when the command needs authentication (`gh help exit-codes`).
local GH_AUTH_REQUIRED = 4

---Parse JSON output from `gh pr list --json number,url`.
---@param json_str string
---@return table[]|nil list of {number: integer, url: string}
function M.parse_pr_list(json_str)
  if not json_str or json_str == "" then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, json_str)
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  return decoded
end

---Build a GitHub file URL with optional line range.
---@param remote_url string e.g. "git@github.com:user/repo.git" or "https://github.com/user/repo.git"
---@param hash string commit hash
---@param rel_path string file path relative to repo root
---@param start_line integer|nil
---@param end_line integer|nil
---@return string|nil url
function M.build_file_url(remote_url, hash, rel_path, start_line, end_line)
  local owner_repo = M.parse_owner_repo(remote_url)
  if not owner_repo then
    return nil
  end

  local url = ("https://github.com/%s/blob/%s/%s"):format(owner_repo, hash, vim.uri_encode(rel_path))

  if start_line then
    url = url .. "#L" .. start_line
    if end_line and end_line ~= start_line then
      url = url .. "-L" .. end_line
    end
  end

  return url
end

---Extract "owner/repo" from a remote URL.
---@param remote_url string
---@return string|nil owner_repo
function M.parse_owner_repo(remote_url)
  if not remote_url then
    return nil
  end
  -- SSH: git@github.com:owner/repo.git
  local owner_repo = remote_url:match("github%.com[:/]([%w%.%-_]+/[%w%.%-_]+)")
  if owner_repo then
    return (owner_repo:gsub("%.git$", ""))
  end
  return nil
end

---Search for PRs containing a commit hash using gh CLI.
---@param hash string commit hash
---@param cwd string directory to run gh from
---@param callback fun(prs: table[]|nil, err: string|nil)
function M.find_prs(hash, cwd, callback)
  local gh = config.values.gh_path
  local state = config.values.pr_state

  system.run({ gh, "pr", "list", "--search", hash, "--state", state, "--json", "number,url", "--limit", "10" }, {
    cwd = cwd,
    missing = "gh CLI not found. Install: https://cli.github.com",
    failed = "gh pr list failed",
  }, function(stdout, err, code)
    if err then
      if code == GH_AUTH_REQUIRED then
        callback(nil, "gh auth login required. Run: gh auth login")
      else
        callback(nil, err)
      end
      return
    end
    callback(M.parse_pr_list(stdout), nil)
  end)
end

local function review_json(args, cwd, label, callback)
  system.run(vim.list_extend({ config.values.gh_path }, args), {
    cwd = cwd,
    missing = "gh CLI not found. Install: https://cli.github.com",
    failed = label .. " failed",
  }, function(stdout, err, code)
    if err then
      callback(nil, code == GH_AUTH_REQUIRED and "gh auth login required. Run: gh auth login" or err)
      return
    end
    local result = M.parse_pr_list(stdout)
    callback(result, not result and ("Invalid JSON from " .. label) or nil)
  end)
end

function M.list_review_prs(repo, cwd, state, callback)
  review_json({
    "pr", "list", "--repo", "github.com/" .. repo, "--state", state,
    "--limit", "100", "--json", "number,title,state,isDraft",
  }, cwd, "gh pr list", callback)
end

local function review_details(repo, cwd, number, callback)
  review_json({
    "pr", "view", tostring(number), "--repo", "github.com/" .. repo,
    "--json", "number,title,body,headRefOid,baseRefOid,changedFiles",
  }, cwd, "gh pr view", callback)
end

function M.load_review(repo, cwd, number, callback)
  review_details(repo, cwd, number, function(pr, err)
    if err then
      callback(nil, err)
      return
    end
    if pr.number ~= number or type(pr.title) ~= "string" then
      callback(nil, "Invalid PR details")
      return
    end
    if type(pr.headRefOid) ~= "string" or not pr.headRefOid:match("^%x+$") or type(pr.baseRefOid) ~= "string" then
      callback(nil, "Missing PR revision information")
      return
    end
    review_json({
      "api", "--hostname", "github.com", "--paginate", "--slurp",
      ("repos/%s/pulls/%d/files?per_page=100"):format(repo, number),
    }, cwd, "gh api (PR files)", function(pages, files_err)
      if files_err then
        callback(nil, files_err)
        return
      end
      if not vim.islist(pages) then
        callback(nil, "Invalid PR file list")
        return
      end
      local files = {}
      for _, page in ipairs(pages) do
        if not vim.islist(page) then
          callback(nil, "Invalid PR file list")
          return
        end
        vim.list_extend(files, page)
      end
      review_details(repo, cwd, number, function(current, current_err)
        if current_err then
          callback(nil, current_err)
          return
        end
        if current.headRefOid ~= pr.headRefOid or current.baseRefOid ~= pr.baseRefOid then
          callback(nil, "PR changed while loading. Run :GitTraceReview again.")
          return
        end
        pr.files = files
        pr.partial = type(pr.changedFiles) == "number" and #files < pr.changedFiles
        callback(pr)
      end)
    end)
  end)
end

return M
