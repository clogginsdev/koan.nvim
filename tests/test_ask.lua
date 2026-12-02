local h = require("helpers")
local ask = require("piwright.ask")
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
  h.ok(lines[1]:find("piwright", 1, true))
  h.ok(line_has_hl(hls, 1, "PiwrightFloatTitle"))
  h.eq(lines[2], "")
  h.eq(lines[3], "› ")
  h.eq(input_row, 3)
  h.eq(lines[4], "")
  h.eq(lines[5], "<CR> ask · <Esc> cancel · <C-o> move to sidebar")
  h.ok(line_has_hl(hls, 5, "PiwrightText"))
  h.ok(line_has_hl(hls, 5, "PiwrightMuted"))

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
  h.ok(line_has_hl(hls, 3, "PiwrightMuted"))
  h.eq(lines[5], "What unit is elapsed in?")
  h.eq(lines[7], "Hint 1/3  question")
  h.ok(line_has_hl(hls, 7, "PiwrightHint"))
  h.ok(line_has_hl(hls, 7, "PiwrightMuted"))
  h.eq(lines[8], "› ")
  h.eq(input_row, 8)
  h.eq(lines[#lines], "n next hint · <C-o> move to sidebar · q close")
  h.ok(line_has_hl(hls, #lines, "PiwrightText"))
  h.ok(line_has_hl(hls, #lines, "PiwrightMuted"))

  thread.turns[2].content = table.concat({
    "Check what unit elapsed is measured in here.",
    "Compare it with the unit refillRate expects.",
    "Trace what happens when ten seconds pass.",
    "How many tokens get added on that call?",
  }, "\n")
  local wrapped, _, wrapped_input = ask.build_lines(thread, 60)
  h.ok(#wrapped <= 14, "first exchange must fit within MAX_HEIGHT")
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
  h.ok(#clipped <= 14, "height must cap at 14 rows")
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
  h.ok(#long_clipped <= 14, "long reply must cap at 14 rows")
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
    local pmarks = vim.api.nvim_buf_get_extmarks(fbuf, ns.piwright_ask_placeholder, 0, -1, { details = true })
    h.eq(#pmarks, 1)
    h.eq(pmarks[1][4].virt_text[1][1], "Follow up on L2–4…")
    h.eq(pmarks[1][4].virt_text[1][2], "PiwrightMuted")

    local fmarks = vim.api.nvim_buf_get_extmarks(fbuf, ns.piwright_ask_float, 0, 1, { details = true })
    h.ok(#fmarks >= 1)
    h.eq(fmarks[1][4].hl_group, "PiwrightFloatTitle")
    h.eq(fmarks[1][4].hl_eol, true)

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
  for i = 1, 16 do
    long_reply[i] = string.format("Answer line %02d", i)
  end
  thread.turns[2].content = table.concat(long_reply, "\n")
  local capped, _, input_row = ask.build_lines(thread, 60)
  h.ok(#capped <= 14, "single long reply must cap at MAX_HEIGHT")
  h.ok(capped[1]:find("Ask about L5–8", 1, true), "title must stay visible when reply is long")
  h.ok(has_line(capped, "Hint 1/3  question"), "hint row must stay visible")
  h.eq(capped[input_row], "› ", "input row must stay visible")
  h.eq(capped[#capped], "n next hint · <C-o> move to sidebar · q close", "footer must stay visible")
  h.ok(has_line(capped, "Answer line 16"), "tail of long assistant text must be kept")
  h.eq(has_line(capped, "Answer line 01"), false, "start of long assistant text should be clipped")

  h.eq(has_line(capped, "you  what does this do?"), false, "you-line should clip when exchange exceeds max_body")

  local smaller, _, small_input = ask.build_lines(thread, 60, 10)
  h.ok(#smaller <= 10, "explicit max_height must cap lines")
  h.ok(smaller[1]:find("Ask about L5–8", 1, true))
  h.ok(has_line(smaller, "Hint 1/3  question"))
  h.eq(smaller[small_input], "› ")
  h.eq(smaller[#smaller], "n next hint · <C-o> move to sidebar · q close")
  h.ok(has_line(smaller, "Answer line 16"))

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

return T
