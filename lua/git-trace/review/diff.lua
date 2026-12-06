local M = {}

---Return added lines and contiguous deletion runs in head-side coordinates.
function M.changes(patch)
  local added, deleted = {}, {}
  if type(patch) ~= "string" then
    return added, deleted
  end
  local row, remaining
  local last_kind
  for _, line in ipairs(vim.split(patch, "\n", { plain = true })) do
    local start, count = line:match("^@@ %-%d+,?%d* %+(%d+),?(%d*) @@")
    if start then
      remaining = count == "" and 1 or tonumber(count)
      row = tonumber(start) + (remaining == 0 and 1 or 0)
      last_kind = nil
    elseif row then
      local kind = line:sub(1, 1)
      if kind == "-" then
        if last_kind == "-" then
          deleted[#deleted].count = deleted[#deleted].count + 1
        else
          deleted[#deleted + 1] = { row = row, count = 1 }
        end
      elseif (kind == "+" or kind == " ") and remaining > 0 then
        if kind == "+" then
          added[#added + 1] = row
        end
        row, remaining = row + 1, remaining - 1
      elseif kind ~= "\\" then
        row = nil
      end
      if kind ~= "\\" then
        last_kind = kind
      end
    end
  end
  return added, deleted
end

return M
