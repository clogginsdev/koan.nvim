local chat = require("piwright.chat")
local sidebar = require("piwright.sidebar")

local M = {}

function M.get()
  local current = chat.current
  if current then
    if current.status == "offline" then
      return "π offline · r retry"
    end
    if current.status == "thinking" or current.status == "streaming" then
      return "π asking…"
    end
  end

  local ok_coach, coach = pcall(require, "piwright.coach")
  if ok_coach and type(coach) == "table" and type(coach.summary) == "function" then
    local ok_sum, summary = pcall(coach.summary, vim.api.nvim_get_current_buf())
    if ok_sum and type(summary) == "string" and summary ~= "" then
      return "π " .. summary
    end
  end

  if current then
    if current.review_count then
      local unit = current.review_count == 1 and "note" or "notes"
      return string.format("π review · %d %s", current.review_count, unit)
    end
    if current.mode == "stuck" then
      return string.format("π hint %d/3", current.hints.level)
    end
    if current.mode == "start" then
      return string.format("π step %d", current.steps.current)
    end
  end

  if sidebar.is_open() then
    return "π coach open"
  end

  return ""
end

return M
