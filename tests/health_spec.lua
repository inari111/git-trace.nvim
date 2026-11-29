local config = require("git-trace.config")
local helpers = require("tests.helpers")

describe(":checkhealth git-trace", function()
  after_each(function()
    config.apply({})
    vim.cmd("silent! %bwipeout!")
  end)

  ---Run the health check and return the report line that mentions `text`.
  local function report_line(text)
    vim.cmd("checkhealth git-trace")
    for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if line:find(text, 1, true) then
        return line
      end
    end
    error("no report line mentions " .. text)
  end

  it("reports git and gh as found", function()
    config.apply({ gh_path = helpers.fake_executable({ "exit 0" }) })
    assert.truthy(report_line("git found"):find("OK", 1, true))
    assert.truthy(report_line("gh found"):find("OK", 1, true))
  end)

  it("warns when gh is missing", function()
    config.apply({ gh_path = "/nonexistent/gh" })
    assert.truthy(report_line("gh CLI not found"):find("WARNING", 1, true))
  end)

  it("reports an error when git is missing", function()
    config.apply({ git_path = "/nonexistent/git" })
    assert.truthy(report_line("git not found"):find("ERROR", 1, true))
  end)
end)
