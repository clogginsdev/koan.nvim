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
  h.eq(qf.title, "Piwright coach")
  h.eq(#qf.items, 5)

  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
end

local function line_has_hl(hls, line_idx, group)
  local row = line_idx - 1
  for _, entry in ipairs(hls) do
    if entry.line == row and (entry.hl_group == group or entry.line_hl_group == group) then
      return true
    end
  end
  return false
end

function T.coach_float_lines_open_and_still_off()
  config.setup({ border = "none" })
  local open_lines, open_hls = coach_float.lines({
    line = 43,
    line_text = "    if (this.tokens > count) {",
    status = "open",
    explanation = "What happens when the limit is zero?",
    docs_source = "MDN · Greater than (>)",
    docs_quote = "The greater than operator returns true if the left operand is greater.",
    docs_url = "https://developer.mozilla.org/en-US/docs/Web/JavaScript",
  }, 58)

  h.eq(vim.fn.strdisplaywidth(open_lines[1]), 58)
  h.ok(open_lines[1]:find("Something seems off", 1, true))
  h.ok(open_lines[1]:find("L43 · SubQ Savant", 1, true))
  h.ok(line_has_hl(open_hls, 1, "PiwrightFloatTitle"))
  h.eq(open_lines[2], "")
  h.eq(open_lines[3], "L43  if (this.tokens > count) {")
  h.ok(line_has_hl(open_hls, 3, "PiwrightWarnText"))
  h.ok(line_has_hl(open_hls, 3, "PiwrightUser"))
  h.eq(open_lines[#open_lines], "n hint   s mark solved   d dismiss   q close")
  h.ok(line_has_hl(open_hls, #open_lines, "PiwrightText"))
  h.ok(line_has_hl(open_hls, #open_lines, "PiwrightMuted"))
  local joined = table.concat(open_lines, "\n")
  h.ok(joined:find("from docs  MDN · Greater than (>)", 1, true))
  h.ok(joined:find("▎ https://developer.mozilla.org/en-US/docs/Web/JavaScript", 1, true))
  local docs_idx = nil
  local url_idx = nil
  for i, l in ipairs(open_lines) do
    if l:find("from docs", 1, true) then
      docs_idx = i
    elseif l:find("▎ https://", 1, true) then
      url_idx = i
    end
  end
  h.ok(docs_idx ~= nil and line_has_hl(open_hls, docs_idx, "PiwrightDocsTag"))
  h.ok(url_idx ~= nil and line_has_hl(open_hls, url_idx, "PiwrightDocs"))
  h.ok(url_idx ~= nil and line_has_hl(open_hls, url_idx, "PiwrightMuted"))

  local still_lines, still_hls = coach_float.lines({
    line = 43,
    line_text = "    if (count < this.tokens) {",
    status = "still_off",
    rechecked = 0,
    still_off = "The boundary case is still excluded.",
    expected = "Zero should be handled without underflow.",
  }, 58)
  h.eq(vim.fn.strdisplaywidth(still_lines[1]), 58)
  h.ok(still_lines[1]:find("Still off", 1, true))
  h.ok(still_lines[1]:find("L43 · re%-checked %d%d:%d%d"))
  h.eq(still_lines[3], "L43  if (count < this.tokens) {")
  local off_idx = nil
  local exp_idx = nil
  for i, l in ipairs(still_lines) do
    if l == "What still looks off" then
      off_idx = i
    elseif l == "What I expected" then
      exp_idx = i
    end
  end
  h.ok(off_idx ~= nil and line_has_hl(still_hls, off_idx, "PiwrightWarnText"))
  h.eq(line_has_hl(still_hls, off_idx, "PiwrightWarn"), false)
  h.ok(exp_idx ~= nil and line_has_hl(still_hls, exp_idx, "PiwrightText"))
  h.eq(still_lines[#still_lines], "n hint   s mark solved   d dismiss   q close")

  config.setup({ border = "rounded" })
  local bordered = coach_float.lines({
    line = 43,
    line_text = "if (this.tokens > count) {",
    status = "open",
    explanation = "Check equality.",
  }, 58)
  h.eq(bordered[1], "L43  if (this.tokens > count) {")
  h.eq(bordered[#bordered], "Check equality.")
  config.setup()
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

    local code_win = vim.api.nvim_get_current_win()
    local win = coach_float.open(item)
    h.ok(win and vim.api.nvim_win_is_valid(win), "coach float window should open")
    h.eq(coach_float.is_open(), true)
    h.eq(coach_float.is_open(buf), true)
    local wcfg = vim.api.nvim_win_get_config(win)
    h.eq(wcfg.relative, "win")
    h.ok(wcfg.row >= 1, "coach float should open below flagged line 1")
    h.eq(vim.wo[win].number, false)
    h.eq(vim.wo[win].relativenumber, false)
    h.eq(vim.wo[win].cursorline, false)
    h.eq(vim.wo[win].cursorcolumn, false)
    h.eq(vim.wo[win].list, false)
    h.eq(vim.wo[win].signcolumn, "no")
    h.eq(vim.wo[win].foldcolumn, "0")

    vim.api.nvim_set_current_win(code_win)
    coach.render(buf, { skip_quickfix = true })
    local open_marks = vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })
    local open_virt = ""
    for _, chunk in ipairs((open_marks[1][4] and open_marks[1][4].virt_text) or {}) do
      open_virt = open_virt .. chunk[1]
    end
    h.eq(open_virt:find("<leader>pw why", 1, true), nil, "why hint must stay hidden while float is open")

    coach_float.close()
    h.eq(coach_float.is_open(), false)
    h.eq(coach_float.is_open(buf), false)
    h.eq(vim.api.nvim_win_is_valid(win), false)
    local closed_marks = vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })
    local closed_virt = ""
    for _, chunk in ipairs((closed_marks[1][4] and closed_marks[1][4].virt_text) or {}) do
      closed_virt = closed_virt .. chunk[1]
    end
    h.ok(closed_virt:find("<leader>pw why", 1, true), "why hint should return once float closes")

    coach.dismiss(item)
    h.eq(#state.items, 0)
    h.eq(coach.summary(buf), nil)
    h.eq(coach.item_at_cursor(), nil)
    h.eq(notes[#notes], "π Dismissed L1. Won't flag this again this session.   0 open")

    local dmarks = vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })
    h.eq(#dmarks, 1, "dismissed line should briefly show confirmation extmark")
    h.eq(vim.trim(dmarks[1][4].sign_text or ""), "·")
    h.eq(dmarks[1][4].sign_hl_group, "PiwrightGhostStale")
    h.eq(dmarks[1][4].virt_text[1][1], "– Dismissed. Won't flag this again this session.")
    h.eq(dmarks[1][4].virt_text[1][2], "PiwrightGhostStale")

    vim.wait(1700, function()
      return #vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, {}) == 0
    end)
    h.eq(#vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, {}), 0, "dismiss confirmation should clear after 1.5s")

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

function T.coach_hint_sets_scope_and_hidden_prompt()
  local chat = require("piwright.chat")
  local history = require("piwright.history")
  local sidebar = require("piwright.sidebar")
  local subq = require("piwright.subq")

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "if tokens > count then" })
  local orig_stream = subq.stream
  local orig_history_path = history.path
  local tmp_history = vim.fn.tempname()
  history.path = function()
    return tmp_history
  end
  config.setup({ guard = { enabled = false } })

  local sent_messages = nil
  subq.stream = function(messages, handlers)
    sent_messages = messages
    handlers.on_done("Trace tokens = 1 and count = 1.")
    return { stop = function() end }
  end

  local ok, err = pcall(function()
    coach.hint({
      bufnr = buf,
      line = 2,
      short = "Look again at this comparison.",
      explanation = "Boundary check when equal.",
    })
    local thread = chat.current
    h.eq(thread.scope_line, 2)
    h.eq(thread.turns[1].kind, "coach_scope")
    h.eq(thread.turns[1].role, "assistant")
    h.eq(thread.turns[2].role, "user")
    h.eq(thread.turns[2].hidden, true)
    h.eq(thread.turns[3].role, "assistant")
    h.eq(thread.turns[3].level, 1)

    local hist = chat.history_messages(thread)
    h.eq(#hist, 2)
    h.eq(hist[1].role, "user")
    h.eq(hist[2].role, "assistant")
    h.ok(sent_messages[#sent_messages].content:find("Something seems off on line 2", 1, true))
  end)

  subq.stream = orig_stream
  history.path = orig_history_path
  pcall(os.remove, tmp_history)
  sidebar.close()
  chat.current = nil
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

function T.solve_still_off_opens_float_before_rendering_why_hint()
  local subq = require("piwright.subq")
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  local orig_complete = subq.complete
  local orig_notify = vim.notify
  vim.notify = function() end
  config.setup({ guard = { enabled = false } })
  subq.complete = function(_, _, cb)
    cb(nil, vim.json.encode({ solved = false, still_off = "still swapped", expected = "allow equality" }))
  end

  local ok, err = pcall(function()
    vim.api.nvim_set_current_buf(buf)
    local lines = { "if (count < this.tokens) {", "  return true;", "}" }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    local state = coach.state(buf)
    coach.add_issues(state, "/tmp/solve.ts", {
      {
        line = 1,
        short = "Look again at this comparison.",
        explanation = "Boundary case.",
        docs_source = "",
        docs_quote = "",
        docs_url = "",
      },
    }, lines)
    coach.render(buf)

    coach.solve(state.items[1])
    local marks = vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })
    h.eq(#marks, 1)
    local virt = marks[1][4].virt_text or {}
    local joined = ""
    for _, chunk in ipairs(virt) do
      joined = joined .. chunk[1]
    end
    h.ok(joined:find("Still off after re-check.", 1, true))
    h.eq(joined:find("<leader>pw why", 1, true), nil, "why hint must not appear while float has focus")
  end)

  subq.complete = orig_complete
  vim.notify = orig_notify
  coach_float.close()
  reset_state(buf)
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

return T
