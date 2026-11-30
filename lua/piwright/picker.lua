local chat = require("piwright.chat")
local sidebar = require("piwright.sidebar")

local M = {}

M.ITEMS = {
  { key = "start", label = "Getting started — plan the first 2–3 steps" },
  { key = "stuck", label = "I'm stuck — hints, one level at a time" },
  { key = "review", label = "Review — notes on what you wrote" },
}

function M.choose(key)
  local win = sidebar.code_win()
  local buf = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_buf(win)
    or vim.api.nvim_get_current_buf()

  if key == "start" or key == "stuck" then
    local thread = chat.new_thread(buf, { source = "sidebar", mode = key })
    sidebar.open()
    sidebar.render(thread)
    local placeholder = key == "start" and "What do you want to build?" or "What are you stuck on?"
    sidebar.focus_input(placeholder)
  elseif key == "review" then
    require("piwright.review").run(buf)
  end
end

function M.open()
  vim.ui.select(M.ITEMS, {
    prompt = "What do you need?",
    format_item = function(item)
      return item.label
    end,
  }, function(item)
    if item then
      M.choose(item.key)
    end
  end)
end

return M
