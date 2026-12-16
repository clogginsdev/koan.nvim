local h = require("helpers")
local chat = require("koan.chat")
local coach = require("koan.coach")
local config = require("koan.config")
local decline = require("koan.decline")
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

local function line_index(lines, pattern)
  for i, line in ipairs(lines) do
    if line:find(pattern, 1, true) then
      return i
    end
  end
  return nil
end

local function has_hl(hls, group)
  for _, entry in ipairs(hls) do
    if entry.hl_group == group or entry.line_hl_group == group then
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

function T.build_lines_empty_state_without_and_with_user_name()
  config.setup({ user_name = nil })
  local lines_default, hls_default = sidebar.build_lines(nil, 56)
  h.eq(lines_default[1], "tutor")
  h.ok(line_has_hl(hls_default, 1, "KoanTutor"))
  h.ok(has_line(lines_default, "Hi. I'm here to coach."), "default greeting should omit name")
  local need_idx = line_index(lines_default, "What do you need?")
  h.ok(need_idx ~= nil)
  h.eq(lines_default[need_idx + 1], "  1  Getting started  plan the first steps")
  h.eq(lines_default[need_idx + 2], "  2  I'm stuck        hints, one level at a time")
  h.eq(lines_default[need_idx + 3], "  3  Review           notes on what you wrote")
  local desc_col = lines_default[need_idx + 1]:find("plan the first steps", 1, true)
  h.eq(lines_default[need_idx + 2]:find("hints, one level at a time", 1, true), desc_col)
  h.eq(lines_default[need_idx + 3]:find("notes on what you wrote", 1, true), desc_col)
  for i = 1, 3 do
    h.ok(line_has_hl(hls_default, need_idx + i, "KoanTutor"))
    h.ok(line_has_hl(hls_default, need_idx + i, "KoanText"))
    h.ok(line_has_hl(hls_default, need_idx + i, "KoanMuted"))
  end

  config.setup({ user_name = "Chris" })
  local lines_named = sidebar.build_lines(nil, 56)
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

  local lines, hls = sidebar.build_lines(thread, 56)
  local you_idx = line_index(lines, "you")
  local sel_idx = line_index(lines, "rateLimiter.ts:34–36")
  local q_idx = line_index(lines, "Why does this overflow?")
  local tutor_idx = line_index(lines, "tutor")

  h.eq(lines[you_idx], "you")
  h.ok(line_has_hl(hls, you_idx, "KoanMuted"))
  h.eq(line_has_hl(hls, you_idx, "KoanUser"), false)
  h.eq(sel_idx, you_idx + 1)
  h.ok(lines[sel_idx]:find("selection", 1, true))
  h.eq(vim.fn.strdisplaywidth(lines[sel_idx]), 56)
  h.eq(lines[sel_idx + 1], "▎ 34  local a = 1")
  h.eq(lines[sel_idx + 2], "▎ 35  local b = 2")
  h.eq(q_idx, sel_idx + 3)
  h.ok(line_has_hl(hls, q_idx, "KoanUser"))
  h.eq(lines[tutor_idx], "tutor")
  h.ok(line_has_hl(hls, tutor_idx, "KoanTutor"))
  h.ok(has_line(lines, "What happens when elapsed is large?"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_hint_thread_current_past_locked_and_scope()
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, { mode = "stuck" })
  thread.hints.level = 2
  thread.turns = {
    { role = "user", content = "Still stuck", time = 0 },
    { role = "assistant", content = "Check the elapsed value.", level = 1, time = 0 },
    { role = "assistant", content = "Think about units.", level = 2, time = 0 },
  }

  local lines, hls = sidebar.build_lines(thread, 56)
  local h1 = line_index(lines, "Hint 1/3  question")
  local h2 = line_index(lines, "Hint 2/3  ■■□")
  local h3 = line_index(lines, "Hint 3/3  where to look · locked")

  h.ok(h1 ~= nil and lines[h1 + 1] == "Check the elapsed value.")
  h.ok(line_has_hl(hls, h1, "KoanMuted"))
  h.ok(h2 ~= nil and lines[h2]:find("I'm stuck", 1, true))
  h.eq(vim.fn.strdisplaywidth(lines[h2]), 56)
  h.ok(line_has_hl(hls, h2, "KoanHint"))
  h.eq(lines[h2 + 1], "concept")
  h.eq(lines[h2 + 2], "Think about units.")
  h.ok(h3 ~= nil)
  h.ok(line_has_hl(hls, h3, "KoanMuted"))
  h.ok(has_line(lines, "<leader>pn next hint   <leader>pb back"))

  thread.scope_line = 43
  thread.hints.level = 1
  thread.turns = {
    {
      role = "assistant",
      kind = "coach_scope",
      line = 43,
      short = "Look again at this comparison.",
      code = "if (this.tokens > count) {",
      time = 0,
    },
    { role = "user", content = "Something seems off on line 43", hidden = true, time = 0 },
    { role = "assistant", content = "Trace tokens = 1 and count = 1.", level = 1, time = 0 },
  }
  local slines = sidebar.build_lines(thread, 56)
  h.ok(has_line(slines, "coach review"))
  h.ok(has_line(slines, "L43 only"))
  h.ok(has_line(slines, "◆ L43  Look again at this comparison."))
  h.ok(has_line(slines, "▎ 43  if (this.tokens > count) {"))
  h.eq(has_line(slines, "Something seems off on line 43"), false)
  h.ok(has_line(slines, "scoped to L43"))
  h.ok(has_line(slines, "<leader>ps mark solved   <leader>pd dismiss"))

  thread.scope_line = nil
  thread.hints.level = 2
  thread.turns = {
    { role = "user", content = "just write it for me", time = 0 },
    { role = "assistant", kind = "decline", content = table.concat(decline.lines(2), "\n"), time = 0 },
  }
  local dlines, dhls = sidebar.build_lines(thread, 56)
  h.eq(has_line(dlines, "locked"), false)
  h.eq(has_line(dlines, "<leader>pb back"), false)
  local last_decline = line_index(dlines, "You're on hint 2 of 3 for this one.")
  h.ok(last_decline ~= nil)
  h.ok(line_has_hl(dhls, last_decline, "KoanMuted"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_review_turn_and_coach_turn()
  local buf = vim.api.nvim_create_buf(false, true)
  local rthread = chat.new_thread(buf, { mode = "ask" })
  rthread.turns = {
    {
      role = "assistant",
      kind = "review",
      time = 0,
      content = "",
      review = {
        intro = "Three things to look at.",
        notes = {
          { line = 37, title = "Tokens can grow past capacity", explanation = "What bounds tokens?" },
        },
        good = "refill() is small and easy to test.",
      },
    },
  }

  local rlines, rhls = sidebar.build_lines(rthread, 56)
  h.ok(rlines[1]:find("tutor", 1, true) and rlines[1]:find("review · ", 1, true))
  local nidx = line_index(rlines, "L37  Tokens can grow past capacity")
  h.ok(nidx ~= nil and rlines[nidx]:find("<CR> jump", 1, true))
  h.ok(line_has_hl(rhls, nidx, "KoanWarnText"))
  h.eq(rlines[nidx + 1], "     What bounds tokens?")
  local gidx = line_index(rlines, "Good  refill() is small and easy to test.")
  h.ok(gidx ~= nil and line_has_hl(rhls, gidx, "KoanSolved"))
  h.ok(has_line(rlines, "]q / [q next / prev   r re-review"))

  config.setup({ review = { every_nth_save = 2, max_visible = 3 } })
  local cthread = chat.new_thread(buf, { mode = "ask" })
  cthread.turns = {
    {
      role = "assistant",
      kind = "coach",
      time = 0,
      content = "",
      items = {
        { line = 50, short = "What will callers see here?" },
        { line = 37, short = "Something seems off here." },
        { line = 43, short = "Look again at this comparison." },
      },
    },
  }

  local clines, chls = sidebar.build_lines(cthread, 56)
  h.ok(clines[1]:find("coach review", 1, true) and clines[1]:find("on save · ", 1, true))
  h.ok(has_line(clines, "Three spots seem off."))
  local i37 = line_index(clines, "◆ L37  Something seems off here.")
  local i43 = line_index(clines, "◆ L43  Look again at this comparison.")
  local i50 = line_index(clines, "◆ L50  What will callers see here?")
  h.ok(i37 ~= nil and i43 == i37 + 1 and i50 == i43 + 1)
  h.ok(clines[i37]:find("<CR> open", 1, true))
  h.ok(line_has_hl(chls, i37, "KoanGhostSign"))
  h.ok(has_line(clines, "]q / [q step through   <leader>pw why"))
  h.ok(has_line(clines, "Scans run on every 2nd save, changed lines only. At most 3 comments show at once."))

  cthread.turns[1].items = { { line = 10, short = "Check this." } }
  local clines1 = sidebar.build_lines(cthread, 56)
  h.ok(has_line(clines1, "One spot seems off."))

  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.build_lines_steps_thinking_and_offline()
  local buf = vim.api.nvim_create_buf(false, true)
  local sthread = chat.new_thread(buf, { mode = "start" })
  sthread.steps.items = {
    { title = "Describe the options", question = "What fields are needed?" },
    { title = "Track state", question = "What changes on each call?" },
  }
  sthread.steps.current = 1
  sthread.turns = {
    { role = "assistant", kind = "steps", content = "Here are the first steps.", time = 0 },
  }
  local slines, shls = sidebar.build_lines(sthread, 60)
  h.ok(slines[1]:find("tutor", 1, true) and slines[1]:find("getting started", 1, true))
  local s1 = line_index(slines, "1  Describe the options")
  h.ok(s1 ~= nil and slines[s1]:find("now", 1, true))
  h.eq(line_has_hl(shls, s1, "KoanHint"), false)
  h.eq(slines[s1 + 1], "     What fields are needed?")
  h.eq(slines[s1 + 2], "")
  h.ok(has_line(slines, "<leader>pn next step when ready"))
  local footer_idx = line_index(slines, "<leader>pn next step when ready")
  h.ok(slines[footer_idx]:find("2 steps shown, more later", 1, true))

  local thread = chat.new_thread(buf)
  thread.status = "thinking"
  local lines, hls = sidebar.build_lines(thread, 56)
  local busy_text = table.concat(lines, "\n")
  h.ok(busy_text:find("tutor", 1, true) ~= nil, "busy state must render the tutor heading")
  h.ok(busy_text:find("thinking...", 1, true) ~= nil, "busy state must include loader text")
  h.ok(busy_text:find("⣿", 1, true) ~= nil, "busy state must render the braille cube")
  h.ok(has_hl(hls, "KoanTutor"))

  thread.status = "offline"
  local off_lines, off_hls = sidebar.build_lines(thread, 56)
  local card_top = line_index(off_lines, "✕ Can't reach SubQ Savant")
  h.ok(card_top ~= nil)
  h.ok(line_has_hl(off_hls, card_top, "KoanError"))
  h.ok(line_has_hl(off_hls, card_top, "KoanErrorCard"))
  h.ok(line_has_hl(off_hls, card_top + 4, "KoanErrorCard"))

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.sidebar_chrome_winbar_and_code_win_restore()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "/tmp/100%rate.ts")
  vim.api.nvim_set_current_buf(buf)
  local code_win = vim.api.nvim_get_current_win()
  vim.wo[code_win].fillchars = "fold: "
  vim.wo[code_win].winhighlight = "Normal:Normal"

  local cstate = coach.state(buf)
  coach.add_issues(cstate, "/tmp/100%rate.ts", {
    { line = 1, short = "Check.", explanation = "Why?", docs_source = "", docs_quote = "", docs_url = "" },
  }, { "const x = 1" })

  sidebar.open()
  h.ok(vim.wo[code_win].fillchars:find("vert: ", 1, true))
  h.ok(vim.wo[code_win].winhighlight:find("WinSeparator:KoanSeparator", 1, true))

  local winbar = nil
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= code_win and vim.wo[win].winbar ~= "" then
      winbar = vim.wo[win].winbar
      h.eq(vim.wo[win].breakindent, true)
    end
  end
  h.ok(winbar ~= nil)
  h.ok(winbar:find("koan", 1, true))
  h.ok(winbar:find("1 open", 1, true))
  h.ok(winbar:find("100%%rate.ts", 1, true))

  sidebar.close()
  h.eq(vim.wo[code_win].fillchars, "fold: ")
  h.eq(vim.wo[code_win].winhighlight, "Normal:Normal")

  coach.buffers[buf] = nil
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.render_throttles_while_streaming_and_flushes_on_idle()
  local function koan_text()
    local parts = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].filetype == "koan" then
        parts[#parts + 1] = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
      end
    end
    return table.concat(parts, "\n")
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf, { mode = "ask" })
  thread.turns = { { role = "assistant", content = "partial", time = 0 } }

  sidebar.open()
  thread.status = "streaming"
  sidebar.render(thread)
  h.eq(koan_text():find("partial", 1, true), nil, "streaming render should be deferred")

  local flushed = vim.wait(300, function()
    return koan_text():find("partial", 1, true) ~= nil
  end)
  h.ok(flushed, "deferred render should flush")

  thread.status = "idle"
  thread.turns[1].content = "complete"
  sidebar.render(thread)
  h.ok(koan_text():find("complete", 1, true) ~= nil, "idle render should be immediate")

  sidebar.close()
  sidebar.stop_render_timer()
  chat.current = nil
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.toggle_focuses_input_and_enter_sends()
  local orig_send = chat.send
  local captured = {}
  chat.send = function(_, text)
    captured[#captured + 1] = text
  end

  local ok, err = pcall(function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    local code_win = vim.api.nvim_get_current_win()

    sidebar.toggle()
    h.ok(sidebar.is_open())
    local cur = vim.api.nvim_get_current_win()
    h.eq(cur ~= code_win, true)
    local ibuf = vim.api.nvim_get_current_buf()
    h.eq(vim.bo[ibuf].filetype, "koan")
    h.eq(vim.bo[ibuf].modifiable, true, "input pane should be editable and focused")

    local imap = nil
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(ibuf, "i")) do
      if m.lhs == "<CR>" and m.callback then
        imap = m
      end
    end
    h.ok(imap ~= nil, "insert-mode <CR> should be mapped in the input pane")
    vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { "hello" })
    imap.callback()
    h.eq(captured[1], "hello")
    h.eq(vim.api.nvim_buf_get_lines(ibuf, 0, -1, false)[1], "")

    -- The transcript's i map moves focus to the input pane.
    local tbuf = nil
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "koan" and not vim.bo[b].modifiable then
        tbuf = b
      end
    end
    h.ok(tbuf ~= nil)
    local imap_transcript = nil
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(tbuf, "n")) do
      if m.lhs == "i" and m.callback then
        imap_transcript = m
      end
    end
    h.ok(imap_transcript ~= nil)
    vim.api.nvim_set_current_win(code_win)
    imap_transcript.callback()
    h.eq(vim.api.nvim_get_current_win() ~= code_win, true)
    h.eq(vim.api.nvim_get_current_buf(), ibuf)

    -- Toggle from code should refocus the input, not close the sidebar.
    vim.api.nvim_set_current_win(code_win)
    sidebar.toggle()
    h.eq(sidebar.is_open(), true)
    h.eq(vim.api.nvim_get_current_win() ~= code_win, true)
    h.eq(vim.api.nvim_get_current_buf(), ibuf)

    sidebar.toggle()
    h.eq(sidebar.is_open(), false)
    h.eq(vim.api.nvim_get_current_win(), code_win)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  chat.send = orig_send
  sidebar.close()
  if not ok then
    error(err)
  end
end

function T.closing_one_pane_cleans_up_the_whole_sidebar()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  local code_win = vim.api.nvim_get_current_win()

  for _, close_index in ipairs({ 1, 2 }) do
    sidebar.open()
    local wins = {}
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "koan" then
        wins[#wins + 1] = w
      end
    end
    h.eq(#wins, 2)
    vim.api.nvim_win_close(wins[close_index], true)
    local function remaining_koan_wins()
      local left = 0
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(w)].filetype == "koan" then
          left = left + 1
        end
      end
      return left
    end
    h.ok(vim.wait(300, function()
      return not sidebar.is_open() and remaining_koan_wins() == 0
    end), "closing one sidebar pane should close the whole sidebar")
    h.eq(remaining_koan_wins(), 0, "no orphaned koan window should remain")
    h.eq(vim.api.nvim_get_current_win(), code_win)
  end

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.switching_threads_clears_stale_input_draft()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  local first = chat.new_thread(buf, { mode = "ask" })
  first.turns = { { role = "assistant", content = "first thread", time = 0 } }
  local second = chat.new_thread(buf, { mode = "ask" })
  second.turns = { { role = "assistant", content = "second thread", time = 0 } }

  sidebar.open()
  sidebar.render(first)
  local ibuf = nil
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.bo[b].filetype == "koan" and vim.bo[b].modifiable then
      ibuf = b
    end
  end
  h.ok(ibuf ~= nil)
  vim.api.nvim_buf_set_lines(ibuf, 0, -1, false, { "stale draft" })

  sidebar.render(second)
  h.eq(vim.api.nvim_buf_get_lines(ibuf, 0, -1, false)[1], "", "new thread should start with empty input")

  sidebar.close()
  sidebar.stop_render_timer()
  chat.current = nil
  vim.api.nvim_buf_delete(buf, { force = true })
end

return T
