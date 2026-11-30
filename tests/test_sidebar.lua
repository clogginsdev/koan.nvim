local h = require("helpers")
local chat = require("piwright.chat")
local config = require("piwright.config")
local sidebar = require("piwright.sidebar")

local T = {}

local function has_line(lines, pattern)
  for _, line in ipairs(lines) do
    if line:find(pattern, 1, true) then
      return true
    end
  end
  return false
end

local function has_hl(hls, group)
  for _, entry in ipairs(hls) do
    if entry.hl_group == group then
      return true
    end
  end
  return false
end

function T.build_lines_empty_state_without_and_with_user_name()
  config.setup({ user_name = nil })
  local lines_default = sidebar.build_lines(nil, "app.lua")
  h.eq(lines_default[1], "π piwright  coach")
  h.eq(lines_default[2], "app.lua")
  h.ok(has_line(lines_default, "Hi. I'm here to coach."), "default greeting should omit name")
  h.ok(has_line(lines_default, "1  Getting started"))
  h.ok(has_line(lines_default, "2  I'm stuck"))
  h.ok(has_line(lines_default, "3  Review"))

  config.setup({ user_name = "Chris" })
  local lines_named = sidebar.build_lines(nil, "app.lua")
  h.ok(has_line(lines_named, "Hi Chris. I'm here to coach."), "named greeting should include user_name")
  config.setup()
end

function T.build_lines_renders_turns_with_role_headers_and_selection()
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, {
    mode = "ask",
    selection = {
      start_line = 34,
      end_line = 36,
      lines = { "local a = 1", "local b = 2" },
    },
  })
  thread.file = "/tmp/rateLimiter.ts"
  thread.turns = {
    { role = "user", content = "Why does this overflow?", time = 0 },
    { role = "assistant", content = "What happens when elapsed is large?", time = 0 },
  }

  local lines, hls = sidebar.build_lines(thread, "rateLimiter.ts")
  h.ok(has_line(lines, "rateLimiter.ts:34–36  selection"))
  h.ok(has_line(lines, "▎ local a = 1"))
  h.ok(has_line(lines, "▎ local b = 2"))
  h.ok(has_line(lines, "you  "))
  h.ok(has_line(lines, "Why does this overflow?"))
  h.ok(has_line(lines, "tutor  "))
  h.ok(has_line(lines, "What happens when elapsed is large?"))
  h.ok(has_hl(hls, "PiwrightUser"))
  h.ok(has_hl(hls, "PiwrightTutor"))
  h.ok(has_hl(hls, "PiwrightMuted"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_stuck_mode_shows_locked_level_3_when_level_2()
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, { mode = "stuck" })
  thread.hints.level = 2
  thread.turns = {
    { role = "user", content = "Still stuck", time = 0 },
    { role = "assistant", content = "Think about boundary values.", time = 0 },
  }

  local lines, hls = sidebar.build_lines(thread, "main.lua")
  h.ok(has_line(lines, "Hint 1/3 · question"))
  h.ok(has_line(lines, "Hint 2/3 · concept"))
  h.ok(has_line(lines, "Hint 3/3 · where to look · locked"))
  h.ok(has_line(lines, "■■□"))
  h.ok(has_line(lines, "<leader>pn next hint   <leader>pb back"))
  h.ok(has_hl(hls, "PiwrightHint"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_thinking_shows_cursor_and_offline_shows_error()
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf)
  thread.status = "thinking"

  local lines, hls = sidebar.build_lines(thread, "main.lua")
  h.eq(lines[#lines], "▍")
  h.ok(has_hl(hls, "PiwrightTutor"))

  thread.status = "offline"
  local off_lines, off_hls = sidebar.build_lines(thread, "main.lua")
  h.ok(has_line(off_lines, "✕ Can't reach SubQ Savant"))
  h.ok(has_hl(off_hls, "PiwrightError"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

return T
