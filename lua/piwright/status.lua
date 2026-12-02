local chat = require("piwright.chat")
local sidebar = require("piwright.sidebar")

local M = {}

local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local spinner_idx = 0

function M.get()
  local current = chat.current
  if current and current.status == "offline" then
    return "π offline · r retry"
  end

  local ok_ask, ask = pcall(require, "piwright.ask")
  if ok_ask and type(ask) == "table" and type(ask.active) == "function" then
    local active = ask.active()
    if active then
      if active.busy then
        spinner_idx = (spinner_idx % #SPINNER) + 1
        return string.format(
          "π %s streaming · L%d–%d",
          SPINNER[spinner_idx],
          active.start_line,
          active.end_line
        )
      end
      return string.format("π asking about L%d–%d", active.start_line, active.end_line)
    end
  end

  if current then
    if current.status == "thinking" or current.status == "streaming" then
      return "π asking…"
    end
    if current.mode == "stuck" then
      local base = string.format("π hint %d/3", current.hints.level)
      if current.scope_line then
        return base .. string.format(" · L%d", current.scope_line)
      end
      return base
    end
    if current.mode == "start" then
      return string.format("π step %d", current.steps.current)
    end
    if current.review_count then
      local unit = current.review_count == 1 and "note" or "notes"
      return string.format("π review · %d %s", current.review_count, unit)
    end
  end

  local ok_coach, coach = pcall(require, "piwright.coach")
  if ok_coach and type(coach) == "table" and type(coach.summary) == "function" then
    local win = sidebar.code_win()
    local code_buf = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_buf(win)
      or vim.api.nvim_get_current_buf()
    local ok_sum, summary = pcall(coach.summary, code_buf)
    if ok_sum and type(summary) == "string" and summary ~= "" then
      return "π " .. summary
    end
  end

  if sidebar.is_open() then
    return "π coach open"
  end

  return "π <leader>pp coach"
end

return M
