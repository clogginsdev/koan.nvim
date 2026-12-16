local h = require("helpers")
local ask = require("koan.ask")
local chat = require("koan.chat")
local config = require("koan.config")
local sidebar = require("koan.sidebar")

local T = {}

local function has_line(lines, pattern)
  for _, line in ipairs(lines) do
    if line:find(pattern, 1, true) then
      return true
    end
  end
  return false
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

function T.build_lines_input_state_borderless_and_bordered()
  config.setup({ border = "none" })
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, {
    source = "float",
    mode = "ask",
    selection = { start_line = 34, end_line = 39, lines = { "const elapsed = now - last;" } },
  })

  local lines, hls, input_row = ask.build_lines(thread, 60)
  h.eq(#lines, 5)
  h.eq(vim.fn.strdisplaywidth(lines[1]), 60)
  h.ok(lines[1]:find("Ask about L34–39", 1, true))
  h.ok(lines[1]:find("koan", 1, true))
  h.ok(line_has_hl(hls, 1, "KoanFloatTitle"))
  h.eq(lines[2], "")
  h.eq(lines[3], "› ")
  h.eq(input_row, 3)
  h.eq(lines[4], "")
  h.eq(lines[5], "<CR> ask · <Esc> cancel · <C-o> move to sidebar")
  h.ok(line_has_hl(hls, 5, "KoanText"))
  h.ok(line_has_hl(hls, 5, "KoanMuted"))

  config.setup({ border = "rounded" })
  local blines, _, binput = ask.build_lines(thread, 60)
  h.eq(blines, { "› " })
  h.eq(binput, 1)

  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_compact_answer_and_scrolls_long_body()
  config.setup({ border = "none" })
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, {
    source = "float",
    mode = "ask",
    selection = {
      start_line = 34,
      end_line = 39,
      lines = { "const elapsed = now - this.lastRefill;" },
    },
  })
  thread.turns = {
    { role = "user", content = "why does this fill up so fast after a pause?", time = 0 },
    { role = "assistant", content = "What unit is elapsed in?", time = 0 },
  }

  local lines, hls, input_row = ask.build_lines(thread, 60)
  h.ok(lines[1]:find("Ask about L34–39", 1, true))
  h.ok(lines[1]:find("only these lines", 1, true))
  h.eq(has_line(lines, "const elapsed"), false, "ask float must not repeat selected code")
  h.eq(has_line(lines, "selection"), false, "ask float must not show selection header")
  h.eq(lines[3], "you  why does this fill up so fast after a pause?")
  h.ok(line_has_hl(hls, 3, "KoanMuted"))
  h.eq(lines[5], "What unit is elapsed in?")
  h.eq(lines[7], "Hint 1/3  question")
  h.ok(line_has_hl(hls, 7, "KoanHint"))
  h.ok(line_has_hl(hls, 7, "KoanMuted"))
  h.eq(lines[8], "› ")
  h.eq(input_row, 8)
  h.eq(lines[#lines], "n next hint · <C-o> move to sidebar · q close")
  h.ok(line_has_hl(hls, #lines, "KoanText"))
  h.ok(line_has_hl(hls, #lines, "KoanMuted"))

  thread.turns[2].content = table.concat({
    "Check what unit elapsed is measured in here.",
    "Compare it with the unit refillRate expects.",
    "Trace what happens when ten seconds pass.",
    "How many tokens get added on that call?",
  }, "\n")
  local wrapped, _, wrapped_input = ask.build_lines(thread, 60)
  h.ok(#wrapped <= ask.MAX_HEIGHT, "first exchange must fit within MAX_HEIGHT")
  h.eq(wrapped[3], "you  why does this fill up so fast after a pause?")
  h.ok(has_line(wrapped, "How many tokens get added on that call?"))
  h.ok(has_line(wrapped, "Hint 1/3  question"))
  h.eq(wrapped[wrapped_input], "› ")
  h.eq(wrapped[#wrapped], "n next hint · <C-o> move to sidebar · q close")

  for i = 1, 6 do
    thread.turns[#thread.turns + 1] = { role = "user", content = "Follow-up " .. i, time = 0 }
    thread.turns[#thread.turns + 1] = { role = "assistant", content = "Reply line " .. i, time = 0 }
  end
  local clipped, _, clipped_input = ask.build_lines(thread, 60)
  h.ok(#clipped <= ask.MAX_HEIGHT, "height must cap at MAX_HEIGHT rows")
  h.eq(clipped[3], "you  Follow-up 6")
  h.eq(clipped[clipped_input], "› ")
  h.eq(clipped[#clipped], "n next hint · <C-o> move to sidebar · q close")
  h.ok(has_line(clipped, "Reply line 6"), "newest body lines must remain visible")

  local long_lines = {}
  for i = 1, 10 do
    long_lines[i] = "Detail line " .. i
  end
  thread.turns[#thread.turns] = { role = "assistant", content = table.concat(long_lines, "\n"), time = 0 }
  local long_clipped, _, long_input = ask.build_lines(thread, 60)
  h.ok(#long_clipped <= ask.MAX_HEIGHT, "long reply must cap at MAX_HEIGHT rows")
  h.ok(long_clipped[1]:find("Ask about L34–39", 1, true), "title must stay visible on long follow-up")
  h.ok(has_line(long_clipped, "Hint 1/3  question"), "hint must stay visible on long follow-up")
  h.eq(long_clipped[long_input], "› ")
  h.eq(long_clipped[#long_clipped], "n next hint · <C-o> move to sidebar · q close")
  h.ok(has_line(long_clipped, "Detail line 10"), "newest body lines must remain visible")

  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.ask_float_closes_when_cursor_leaves_selection()
  config.setup({ border = "none" })
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    "line 1",
    "line 2",
    "line 3",
    "line 4",
    "line 5",
    "line 6",
  })
  vim.api.nvim_buf_set_mark(buf, "<", 2, 0, {})
  vim.api.nvim_buf_set_mark(buf, ">", 4, 0, {})

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    h.ok(ask.active() ~= nil)

    vim.api.nvim_set_current_win(code_win)
    vim.api.nvim_win_set_cursor(code_win, { 3, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
    h.ok(ask.active() ~= nil, "moving inside selection should keep float open")

    vim.api.nvim_win_set_cursor(code_win, { 6, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
    h.eq(ask.active(), nil, "moving outside selection should close float")
  end)

  vim.cmd("stopinsert")
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.ask_redraw_sets_followup_placeholder_and_title_hl()
  config.setup({ border = "none" })
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c", "d", "e" })
  vim.api.nvim_buf_set_mark(buf, "<", 2, 0, {})
  vim.api.nvim_buf_set_mark(buf, ">", 4, 0, {})

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    local fwin = vim.api.nvim_get_current_win()
    local fbuf = vim.api.nvim_win_get_buf(fwin)

    local thread = chat.new_thread(buf, {
      source = "float",
      mode = "ask",
      selection = { start_line = 2, end_line = 4, lines = { "b", "c", "d" } },
    })
    thread.turns = {
      { role = "user", content = "what does this do?", time = 0 },
      { role = "assistant", content = "Trace the values on line 3.", time = 0 },
    }
    ask.redraw(thread)

    local ns = vim.api.nvim_get_namespaces()
    local pmarks = vim.api.nvim_buf_get_extmarks(fbuf, ns.koan_ask_placeholder, 0, -1, { details = true })
    h.eq(#pmarks, 1)
    h.eq(pmarks[1][4].virt_text[1][1], "Follow up on L2–4…")
    h.eq(pmarks[1][4].virt_text[1][2], "KoanMuted")

    local fmarks = vim.api.nvim_buf_get_extmarks(fbuf, ns.koan_ask_float, 0, 1, { details = true })
    h.ok(#fmarks >= 1)
    h.eq(fmarks[1][4].hl_group, "KoanFloatTitle")
    h.eq(fmarks[1][4].hl_eol, true)

    thread.status = "thinking"
    ask.redraw(thread)
    local row = vim.api.nvim_win_get_cursor(fwin)[1]
    vim.api.nvim_buf_set_lines(fbuf, row - 1, row, false, { "› draft" })
    local tick = vim.api.nvim_buf_get_changedtick(fbuf)
    vim.wait(220, function() return false end)
    h.eq(vim.api.nvim_buf_get_changedtick(fbuf), tick, "loader should not rewrite the popup")
    thread.status = "idle"
    ask.refresh(thread)
    h.ok(vim.tbl_contains(vim.api.nvim_buf_get_lines(fbuf, 0, -1, false), "› draft"))

    vim.api.nvim_win_close(fwin, true)
  end)

  vim.cmd("stopinsert")
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.build_lines_strips_fences_and_caps_long_single_reply()
  config.setup({ border = "none" })
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, {
    source = "float",
    mode = "ask",
    selection = { start_line = 5, end_line = 8, lines = { "function M.new() end" } },
  })
  local raw = "Try tracing it:\n```lua\nlocal x = 1\n```\nWhat value does x hold?"
  thread.turns = {
    { role = "user", content = "what does this do?", time = 0 },
    { role = "assistant", content = raw, time = 0 },
  }

  local lines = ask.build_lines(thread, 60)
  h.eq(has_line(lines, "```"), false, "markdown fences must be stripped from display")
  h.ok(has_line(lines, "local x = 1"), "inner fence lines must remain visible as plain text")
  h.eq(thread.turns[2].content, raw, "fence stripping must be display-only")

  local long_reply = {}
  for i = 1, ask.MAX_HEIGHT + 10 do
    long_reply[i] = string.format("Answer line %02d", i)
  end
  thread.turns[2].content = table.concat(long_reply, "\n")
  local capped, _, input_row = ask.build_lines(thread, 60)
  h.ok(#capped <= ask.MAX_HEIGHT, "single long reply must cap at MAX_HEIGHT")
  h.ok(capped[1]:find("Ask about L5–8", 1, true), "title must stay visible when reply is long")
  h.ok(has_line(capped, "Hint 1/3  question"), "hint row must stay visible")
  h.eq(capped[input_row], "› ", "input row must stay visible")
  h.eq(capped[#capped], "n next hint · <C-o> move to sidebar · q close", "footer must stay visible")
  h.ok(has_line(capped, string.format("Answer line %02d", ask.MAX_HEIGHT + 10)), "tail of long assistant text must be kept")
  h.eq(has_line(capped, "Answer line 01"), false, "start of long assistant text should be clipped")

  h.eq(has_line(capped, "you  what does this do?"), false, "you-line should clip when exchange exceeds max_body")

  local smaller, _, small_input = ask.build_lines(thread, 60, 10)
  h.ok(#smaller <= 10, "explicit max_height must cap lines")
  h.ok(smaller[1]:find("Ask about L5–8", 1, true))
  h.ok(has_line(smaller, "Hint 1/3  question"))
  h.eq(smaller[small_input], "› ")
  h.eq(smaller[#smaller], "n next hint · <C-o> move to sidebar · q close")
  h.ok(has_line(smaller, string.format("Answer line %02d", ask.MAX_HEIGHT + 10)))

  for _, tight_cap in ipairs({ 6, 5, 4 }) do
    local tight, _, tight_input = ask.build_lines(thread, 60, tight_cap)
    h.ok(#tight <= tight_cap, "tight cap " .. tight_cap .. " must never be exceeded")
    h.ok(tight[1]:find("Ask about L5–8", 1, true), "title must stay visible at cap " .. tight_cap)
    h.ok(has_line(tight, "Hint 1/3  question"), "hint must stay visible at cap " .. tight_cap)
    h.eq(tight[tight_input], "› ", "input must stay visible at cap " .. tight_cap)
    h.eq(tight[#tight], "n next hint · <C-o> move to sidebar · q close", "footer must stay visible at cap " .. tight_cap)
  end

  -- Exact fit boundary: earlier turns push #body > max_body (8), while the latest exchange
  -- is exactly 8 body rows (you + blank + 5 assistant lines + blank) vs 9 body rows.
  thread.turns = {
    { role = "user", content = "first question", time = 0 },
    { role = "assistant", content = "first answer", time = 0 },
    { role = "user", content = "latest question", time = 0 },
    { role = "assistant", content = table.concat({ "L1", "L2", "L3", "L4", "L5" }, "\n"), time = 0 },
  }
  local exact, _, exact_input = ask.build_lines(thread, 60, 14)
  h.ok(#exact <= 14)
  h.eq(exact[3], "you  latest question", "exact-fit exchange should start at last_user_row")
  h.ok(has_line(exact, "L5"))
  h.eq(exact[exact_input], "› ")
  h.eq(exact[#exact], "n next hint · <C-o> move to sidebar · q close")

  thread.turns[4].content = table.concat({ "L1", "L2", "L3", "L4", "L5", "L6" }, "\n")
  local over_one, _, over_input = ask.build_lines(thread, 60, 14)
  h.ok(#over_one <= 14, "one line over max_body must clip to cap")
  h.ok(over_one[1]:find("Ask about L5–8", 1, true))
  h.eq(has_line(over_one, "you  latest question"), false, "exchange over max_body should keep tail")
  h.ok(has_line(over_one, "L6"))
  h.eq(over_one[over_input], "› ")
  h.eq(over_one[#over_one], "n next hint · <C-o> move to sidebar · q close")

  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.ask_open_sets_clean_float_window_options()
  config.setup({ border = "none" })
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c", "d", "e", "f" })
  vim.api.nvim_buf_set_mark(buf, "<", 2, 0, {})
  vim.api.nvim_buf_set_mark(buf, ">", 4, 0, {})

  local saved = {
    number = vim.wo[code_win].number,
    relativenumber = vim.wo[code_win].relativenumber,
    cursorline = vim.wo[code_win].cursorline,
    cursorcolumn = vim.wo[code_win].cursorcolumn,
    list = vim.wo[code_win].list,
    signcolumn = vim.wo[code_win].signcolumn,
    foldcolumn = vim.wo[code_win].foldcolumn,
  }
  vim.wo[code_win].number = true
  vim.wo[code_win].relativenumber = true
  vim.wo[code_win].cursorline = true
  vim.wo[code_win].cursorcolumn = true
  vim.wo[code_win].list = true
  vim.wo[code_win].signcolumn = "yes"
  vim.wo[code_win].foldcolumn = "1"

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    local fwin = vim.api.nvim_get_current_win()
    h.eq(vim.wo[fwin].number, false)
    h.eq(vim.wo[fwin].relativenumber, false)
    h.eq(vim.wo[fwin].cursorline, false)
    h.eq(vim.wo[fwin].cursorcolumn, false)
    h.eq(vim.wo[fwin].list, false)
    h.eq(vim.wo[fwin].signcolumn, "no")
    h.eq(vim.wo[fwin].foldcolumn, "0")
    vim.api.nvim_win_close(fwin, true)
  end)

  vim.cmd("stopinsert")
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
    for k, v in pairs(saved) do
      vim.wo[code_win][k] = v
    end
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end


function T.build_lines_scrolls_through_long_reply()
  config.setup({ border = "none" })
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, {
    source = "float",
    mode = "ask",
    selection = { start_line = 1, end_line = 1, lines = { "x" } },
  })
  local answer = {}
  local count = ask.MAX_HEIGHT + 10
  for i = 1, count do
    answer[i] = string.format("Answer line %02d", i)
  end
  thread.turns = {
    { role = "user", content = "what now?", time = 0 },
    { role = "assistant", content = table.concat(answer, "\n"), time = 0 },
  }

  local tail, _, _, info = ask.build_lines(thread, 60)
  h.ok(info.max_scroll > 0, "long reply should be scrollable")
  h.eq(info.scroll, 0)
  h.ok(has_line(tail, string.format("Answer line %02d", count)), "tail visible by default")
  h.eq(has_line(tail, "Answer line 01"), false, "start clipped by default")
  h.ok(tail[1]:find("scroll", 1, true) ~= nil, "title hints that the reply scrolls")

  local top, _, _, top_info = ask.build_lines(thread, 60, nil, info.max_scroll)
  h.eq(top_info.scroll, info.max_scroll)
  h.eq(has_line(top, "Answer line 01"), true, "scrolling reaches the start")
  h.eq(has_line(top, string.format("Answer line %02d", count)), false, "scrolling moves past the tail")

  local clamped, _, _, clamped_info = ask.build_lines(thread, 60, nil, info.max_scroll + 50)
  h.eq(clamped_info.scroll, info.max_scroll, "scroll offset must clamp")
  h.ok(has_line(clamped, "Answer line 01"))

  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
end


function T.ask_float_scroll_keymap_moves_through_long_reply()
  config.setup({ border = "none" })
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c" })

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    local fwin = vim.api.nvim_get_current_win()
    local fbuf = vim.api.nvim_win_get_buf(fwin)
    local thread = chat.new_thread(buf, {
      source = "float",
      mode = "ask",
      selection = { start_line = 1, end_line = 1, lines = { "a" } },
    })
    local answer = {}
    local count = ask.MAX_HEIGHT + 10
    for i = 1, count do
      answer[i] = string.format("Answer line %02d", i)
    end
    thread.turns = {
      { role = "user", content = "what now?", time = 0 },
      { role = "assistant", content = table.concat(answer, "\n"), time = 0 },
    }
    ask.redraw(thread)

    local k_cb = nil
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(fbuf, "n")) do
      if m.lhs == "k" and m.callback then
        k_cb = m.callback
      end
    end
    h.ok(k_cb ~= nil, "ask float must map k to scroll up")
    local before = table.concat(vim.api.nvim_buf_get_lines(fbuf, 0, -1, false), "\n")
    h.ok(before:find(string.format("Answer line %02d", count), 1, true) ~= nil)
    for _ = 1, ask.MAX_HEIGHT + 20 do
      k_cb()
    end
    local after = table.concat(vim.api.nvim_buf_get_lines(fbuf, 0, -1, false), "\n")
    h.ok(after:find("Answer line 01", 1, true) ~= nil, "scrolling to top must reveal the start")

    vim.api.nvim_win_close(fwin, true)
  end)

  vim.cmd("stopinsert")
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end


function T.global_next_targets_open_ask_float_thread()
  config.setup({ border = "none" })
  local code_win = sidebar.code_win()
  local orig_win = vim.api.nvim_get_current_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "a", "b", "c" })

  local orig_next = chat.next
  local captured = nil
  chat.next = function(thread)
    captured = thread
  end

  local orig_notify = vim.notify
  local notified = {}
  vim.notify = function(msg)
    notified[#notified + 1] = msg
  end

  local ok, err = pcall(function()
    require("koan").setup({ check_on_startup = false })
    ask.open(false)
    vim.cmd("stopinsert")
    local thread = ask.current()
    h.ok(thread ~= nil, "open ask float must expose its thread")
    vim.cmd("Koan next")
    h.eq(captured, thread, "global next must use the ask float thread")
    h.eq(#notified, 0, "global next must not report nothing to step through")
  end)

  chat.next = orig_next
  vim.notify = orig_notify
  vim.cmd("stopinsert")
  require("koan.ask").open(false)
  -- close any float left open
  local cur = vim.api.nvim_get_current_win()
  if cur ~= code_win then
    pcall(vim.api.nvim_win_close, cur, true)
  end
  if vim.api.nvim_win_is_valid(orig_win) then
    vim.api.nvim_set_current_win(orig_win)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end

return T
