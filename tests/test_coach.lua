local h = require("helpers")
local coach = require("piwright.coach")
local coach_float = require("piwright.coach_float")
local config = require("piwright.config")

local T = {}

local function reset_state(buf)
  coach.dismissed = {}
  if buf then
    coach.buffers[buf] = nil
  end
  config.setup()
end

function T.should_scan_cadence()
  h.eq(coach.should_scan(1, 2), false)
  h.eq(coach.should_scan(2, 2), true)
  h.eq(coach.should_scan(3, 2), false)
  h.eq(coach.should_scan(4, 2), true)

  h.eq(coach.should_scan(1, 1), true)
  h.eq(coach.should_scan(2, 1), true)
  h.eq(coach.should_scan(3, 1), true)
end

function T.changed_lines_cases()
  h.eq(coach.changed_lines(nil, "a\nb\nc"), { 1, 2, 3 })
  h.eq(coach.changed_lines("a\nb\nc", "a\nB\nc"), { 2 })
  h.eq(coach.changed_lines("a\nc", "a\nb\nc"), { 2 })
  h.eq(coach.changed_lines("a\nb\nc", "a\nc"), { 1 })
  h.eq(coach.changed_lines("a\nb\nc", "b\nc"), { 1 })
  h.eq(coach.changed_lines("a\nb", "a\nb"), {})
end

function T.visible_caps_and_sorts_by_line()
  local items = {
    { id = 1, line = 20, status = "open" },
    { id = 2, line = 5, status = "open" },
    { id = 3, line = 12, status = "stale" },
    { id = 4, line = 3, status = "still_off" },
    { id = 5, line = 30, status = "open" },
  }
  local vis = coach.visible(items, 3)
  h.eq(#vis, 3)
  h.eq(vis[1].line, 3)
  h.eq(vis[2].line, 5)
  h.eq(vis[3].line, 12)
end

function T.key_normalizes_whitespace()
  local k1 = coach.key("/tmp/a.lua", "   local x = 1   ")
  local k2 = coach.key("/tmp/a.lua", "local x = 1")
  h.eq(k1, k2)
end

function T.add_issues_skips_dismissed_and_occupied_lines()
  reset_state()
  local file = "/tmp/sample.lua"
  local lines = { "local a = 1", "local b = 2", "local c = 3" }
  local state = { saves = 0, snapshot = nil, items = {}, next_id = 1 }

  coach.dismissed[coach.key(file, "local a = 1")] = true

  local added = coach.add_issues(state, file, {
    {
      line = 1,
      short = "Off here.",
      explanation = "Dismissed issue",
      docs_source = "",
      docs_quote = "",
      docs_url = "",
    },
    {
      line = 2,
      short = "Check b.",
      explanation = "Why is b 2?",
      docs_source = "",
      docs_quote = "",
      docs_url = "",
    },
    {
      line = 2,
      short = "Duplicate line.",
      explanation = "Should skip same line",
      docs_source = "",
      docs_quote = "",
      docs_url = "",
    },
  }, lines)

  h.eq(added, 1)
  h.eq(#state.items, 1)
  h.eq(state.items[1].line, 2)
  h.eq(state.items[1].short, "Check b.")
  reset_state()
end

function T.summary_strings()
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)

  h.eq(coach.summary(buf), nil)

  coach.buffers[buf] = {
    saves = 0,
    snapshot = nil,
    next_id = 3,
    items = {
      { id = 1, line = 10, status = "open" },
      { id = 2, line = 4, status = "open" },
    },
  }
  h.eq(coach.summary(buf), "◆ 2 open")

  coach.buffers[buf].items[1].status = "stale"
  h.eq(coach.summary(buf), "◆ 2 open · L10 stale")

  coach.buffers[buf].items[2].status = "stale"
  h.eq(coach.summary(buf), "◆ 2 open · L4 stale")

  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.stale_detection_on_real_buffer()
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  local initial = { "local a = 1", "if a > 0 then", "  return a", "end" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial)

  local state = coach.state(buf)
  local added = coach.add_issues(state, "/tmp/stale.lua", {
    {
      line = 2,
      short = "Look again at this comparison.",
      explanation = "What happens when a is 0?",
      docs_source = "Lua manual",
      docs_quote = "Relational operators compare values.",
      docs_url = "https://www.lua.org/manual/5.4/",
    },
  }, initial)

  h.eq(added, 1)
  coach.render(buf)
  h.eq(state.items[1].status, "open")

  vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "if a >= 0 then" })
  coach.on_change(buf)
  h.eq(state.items[1].status, "stale")

  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.render_caps_virt_text_at_3_and_quickfix_has_all_5()
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  local lines = { "l1", "l2", "l3", "l4", "l5", "l6" }
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

  local state = coach.state(buf)
  local issues = {}
  for i = 1, 5 do
    issues[i] = {
      line = i,
      short = "Note " .. i,
      explanation = "Think about line " .. i,
      docs_source = "",
      docs_quote = "",
      docs_url = "",
    }
  end

  local added = coach.add_issues(state, "/tmp/five.lua", issues, lines)
  h.eq(added, 5)

  coach.render(buf)

  local marks = vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })
  h.eq(#marks, 5)

  local with_virt = 0
  for _, mark in ipairs(marks) do
    local details = mark[4]
    if details and details.virt_text and #details.virt_text > 0 then
      with_virt = with_virt + 1
    end
  end
  h.eq(with_virt, 3)

  local qf = vim.fn.getqflist({ title = 1, items = 1 })
  h.eq(qf.title, "piwright coach")
  h.eq(#qf.items, 5)

  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.coach_float_lines_open_and_still_off()
  config.setup()
  local open_lines = coach_float.lines({
    line = 43,
    status = "open",
    explanation = "What happens when the limit is zero?",
    docs_source = "MDN · Greater than (>)",
    docs_quote = "The greater than operator returns true if the left operand is greater.",
    docs_url = "https://developer.mozilla.org/en-US/docs/Web/JavaScript",
  })

  h.eq(open_lines[1], "L43 · SubQ Savant")
  h.eq(open_lines[#open_lines], "n hint   s mark solved   d dismiss   q close")
  local joined = table.concat(open_lines, "\n")
  h.ok(joined:find("MDN · Greater than (>)", 1, true))
  h.ok(joined:find("▎ ", 1, true))

  local still_lines = coach_float.lines({
    line = 43,
    status = "still_off",
    rechecked = 0,
    still_off = "The boundary case is still excluded.",
    expected = "Zero should be handled without underflow.",
  })
  local joined_still = table.concat(still_lines, "\n")
  h.ok(still_lines[1]:find("^L43 · re%-checked %d%d:%d%d$"))
  h.ok(joined_still:find("What still looks off", 1, true))
  h.ok(joined_still:find("What I expected", 1, true))
  h.eq(still_lines[#still_lines], "n hint   s mark solved   d dismiss   q close")
end

function T.dismiss_and_coach_float_open_close()
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  local orig_notify = vim.notify
  local notes = {}
  vim.notify = function(msg)
    notes[#notes + 1] = msg
  end

  local ok, err = pcall(function()
    vim.api.nvim_set_current_buf(buf)
    local lines = { "local total = a + b", "return total" }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    local state = coach.state(buf)
    coach.add_issues(state, "/tmp/dismiss.lua", {
      {
        line = 1,
        short = "Something seems off here.",
        explanation = "Can a or b be nil?",
        docs_source = "Lua manual",
        docs_quote = "Arithmetic on nil raises an error.",
        docs_url = "https://www.lua.org/manual/5.4/",
      },
    }, lines)
    coach.render(buf)

    local item = coach.item_at_cursor()
    h.ok(item ~= nil, "expected item at cursor line 1")

    local win = coach_float.open(item)
    h.ok(win and vim.api.nvim_win_is_valid(win), "coach float window should open")
    coach_float.close()
    h.eq(vim.api.nvim_win_is_valid(win), false)

    coach.dismiss(item)
    h.eq(#state.items, 0)
    h.eq(coach.item_at_cursor(), nil)
    h.ok(notes[#notes]:find("Dismissed L1", 1, true))

    local readded = coach.add_issues(state, "/tmp/dismiss.lua", {
      {
        line = 1,
        short = "Something seems off here.",
        explanation = "Can a or b be nil?",
        docs_source = "",
        docs_quote = "",
        docs_url = "",
      },
    }, lines)
    h.eq(readded, 0)
  end)

  vim.notify = orig_notify
  coach_float.close()
  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

return T
