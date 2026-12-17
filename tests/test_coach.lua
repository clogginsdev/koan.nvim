local h = require("helpers")
local coach = require("koan.coach")
local coach_float = require("koan.coach_float")
local config = require("koan.config")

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
  h.eq(qf.title, "Koan coach")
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
  h.ok(line_has_hl(open_hls, 1, "KoanFloatTitle"))
  h.eq(open_lines[2], "")
  h.eq(open_lines[3], "L43  if (this.tokens > count) {")
  h.ok(line_has_hl(open_hls, 3, "KoanWarnText"))
  h.ok(line_has_hl(open_hls, 3, "KoanUser"))
  h.eq(open_lines[#open_lines], "n hint   s mark solved   d dismiss   q close")
  h.ok(line_has_hl(open_hls, #open_lines, "KoanText"))
  h.ok(line_has_hl(open_hls, #open_lines, "KoanMuted"))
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
  h.ok(docs_idx ~= nil and line_has_hl(open_hls, docs_idx, "KoanDocsTag"))
  h.ok(url_idx ~= nil and line_has_hl(open_hls, url_idx, "KoanDocs"))
  h.ok(url_idx ~= nil and line_has_hl(open_hls, url_idx, "KoanMuted"))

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
  h.ok(off_idx ~= nil and line_has_hl(still_hls, off_idx, "KoanWarnText"))
  h.eq(line_has_hl(still_hls, off_idx, "KoanWarn"), false)
  h.ok(exp_idx ~= nil and line_has_hl(still_hls, exp_idx, "KoanText"))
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
    h.eq(dmarks[1][4].sign_hl_group, "KoanGhostStale")
    h.eq(dmarks[1][4].virt_text[1][1], "– Dismissed. Won't flag this again this session.")
    h.eq(dmarks[1][4].virt_text[1][2], "KoanGhostStale")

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
  local chat = require("koan.chat")
  local history = require("koan.history")
  local sidebar = require("koan.sidebar")
  local provider = require("koan.provider")

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "if tokens > count then" })
  local orig_stream = provider.stream
  local orig_history_path = history.path
  local tmp_history = vim.fn.tempname()
  history.path = function()
    return tmp_history
  end
  config.setup({ guard = { enabled = false } })

  local sent_messages = nil
  provider.stream = function(messages, handlers)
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

  provider.stream = orig_stream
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
  local provider = require("koan.provider")
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  local orig_complete = provider.complete
  local orig_notify = vim.notify
  vim.notify = function() end
  config.setup({ guard = { enabled = false } })
  provider.complete = function(_, _, cb)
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

  provider.complete = orig_complete
  vim.notify = orig_notify
  coach_float.close()
  reset_state(buf)
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

function T.on_save_verifies_docs_links_before_rendering()
  local provider = require("koan.provider")
  local search = require("koan.search")
  local buf = vim.api.nvim_create_buf(false, true)
  reset_state(buf)
  vim.bo[buf].filetype = "lua"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "local b = 2", "local c = 3" })

  local orig_complete = provider.complete
  local orig_lookup = search.lookup
  local orig_notify = vim.notify
  vim.notify = function() end
  config.setup({ guard = { enabled = false }, review = { every_nth_save = 1, max_visible = 3 } })

  provider.complete = function(_, _, cb)
    cb(
      nil,
      vim.json.encode({
        issues = {
          {
            line = 1,
            short = "Check format.",
            explanation = "Check specifier.",
            docs_source = "",
            docs_quote = "",
            docs_url = "https://bad.example/dead",
          },
          {
            line = 2,
            short = "Check pairs.",
            explanation = "Order is unspecified.",
            docs_source = "Lua manual · pairs",
            docs_quote = "The order is not specified.",
            docs_url = "https://bad.example/nope",
          },
        },
      })
    )
  end

  local pending = {}
  local seen_topics = {}
  search.lookup = function(opts, cb)
    seen_topics[#seen_topics + 1] = opts
    pending[#pending + 1] = { opts = opts, cb = cb }
  end

  local ok, err = pcall(function()
    coach.on_save(buf)
    h.eq(#pending, 2, "lookup should start for every issue")
    h.eq(#coach.state(buf).items, 0, "issues must not render before lookups finish")
    h.eq(seen_topics[1].topic, "Check format.")
    h.eq(seen_topics[1].filetype, "lua")
    h.eq(seen_topics[2].topic, "Lua manual · pairs")

    pending[1].cb({
      url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format",
      title = "Lua 5.4 Reference Manual",
      highlight = "Returns a formatted version of its arguments.",
    })
    h.eq(#coach.state(buf).items, 0, "must wait for all lookups before rendering")

    pending[2].cb(nil)
    local items = coach.state(buf).items
    h.eq(#items, 2)
    h.eq(items[1].docs_url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
    h.eq(items[1].docs_source, "Lua 5.4 Reference Manual")
    h.eq(items[1].docs_quote, "Returns a formatted version of its arguments.")

    h.eq(items[2].docs_url, "", "unverified url must be cleared when lookup returns nil")
    h.eq(items[2].docs_source, "Lua manual · pairs", "source kept when url cleared")
    h.eq(items[2].docs_quote, "The order is not specified.", "quote kept when url cleared")
  end)

  provider.complete = orig_complete
  search.lookup = orig_lookup
  vim.notify = orig_notify
  reset_state(buf)
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

function T.edits_invalidate_pending_scans_and_link_checks()
  local chat = require("koan.chat")
  local search = require("koan.search")
  local buf = vim.api.nvim_create_buf(false, true)
  local check, lookup = chat.checked_json, search.lookup
  local complete, verified
  chat.checked_json = function(_, _, _, _, cb) complete = cb end
  search.lookup = function(_, cb) verified = cb end
  config.setup({ review = { every_nth_save = 1 } })
  local ok, err = pcall(function()
    local result = { issues = { { line = 1, short = "Division?" } } }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "return a / b" })
    coach.on_save(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "return a / c" })
    complete(nil, result)
    h.eq(verified, nil)
    coach.on_save(buf)
    complete(nil, result)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "print(1)" })
    verified(nil)
    h.eq(coach.state(buf).items, {})
    h.eq(coach.state(buf).snapshot, nil)
  end)
  chat.checked_json, search.lookup = check, lookup
  vim.api.nvim_buf_delete(buf, { force = true })
  reset_state(buf)
  config.setup()
  assert(ok, err)
end

function T.scattered_edits_are_numbered_without_unmarked_background()
  local chat = require("koan.chat")
  local buf = vim.api.nvim_create_buf(false, true)
  local before, after = {}, {}
  for i = 1, 70 do
    before[i] = "unchanged_" .. i
    after[i] = i % 2 == 1 and ("edited_" .. i) or before[i]
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, after)
  coach.state(buf).snapshot = table.concat(before, "\n")
  config.setup({ review = { every_nth_save = 1 } })
  local original, sent = chat.checked_json, nil
  chat.checked_json = function(_, messages) sent = messages end
  local ok, err = pcall(coach.on_save, buf)
  chat.checked_json = original
  reset_state(buf)
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(ok, err)
  h.ok(sent[#sent].content:find("numbered changed lines", 1, true))
  h.ok(sent[2].content:find("L69: edited_69", 1, true))
  h.eq(sent[2].content:find("unchanged_", 1, true), nil)
end

local function with_save_review(opts, lines, body)
  local provider = require("koan.provider")
  local complete, decide = provider.complete, provider.decide
  local buf = vim.api.nvim_create_buf(false, true)
  opts.review = { every_nth_save = 1 }
  config.setup(opts)
  coach.state(buf).snapshot = "before"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local sent, checks = {}, {}
  provider.complete = function(messages, options, cb)
    h.ok(#vim.json.encode(provider.chat_body(messages, options)) <= config.max_context_tokens() * 4)
    sent[#sent + 1] = messages[2].content
    cb(nil, '{"issues":[]}')
  end
  provider.decide = function(state, question, instructions, criteria, cb)
    h.ok(#vim.json.encode(provider.decide_body(state, question, instructions, criteria)) <= opts.guard.max_context_tokens * 4)
    checks[#checks + 1] = state
    cb(nil, 0)
  end
  local ok, err = pcall(body, buf, sent, checks)
  provider.complete, provider.decide = complete, decide
  reset_state(buf)
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(ok, err)
end

function T.save_review_batches_fit_the_guard_and_include_new_edits()
  local lines = {}
  for i = 1, 100 do lines[i] = "edited_" .. i .. string.rep('"', 50) end
  with_save_review({ guard = { max_context_tokens = 2048 } }, lines, function(buf, sent, checks)
    coach.on_save(buf)
    h.eq(#checks, 1)
    h.ok(not sent[1]:find(lines[100], 1, true))
    vim.api.nvim_buf_set_lines(buf, 99, 100, false, { "newest" })
    coach.on_save(buf)
    h.ok(sent[2]:find("L100: newest", 1, true))
    for _ = 1, 6 do coach.on_save(buf) end
    h.eq(#checks, #sent)
    h.ok(#sent < 8, "review should drain after all edits have been checked")
    for i, source in ipairs(sent) do
      for row in source:gmatch("L%d+: [^\n]+") do
        h.ok(checks[i]:find(row, 1, true), "guard missed " .. row)
      end
    end
    h.ok(table.concat(sent):find(lines[99], 1, true))
  end)
end

function T.unexpectedly_long_review_retries_smaller_batches_without_publishing()
  local opts = { guard = { max_context_tokens = 2048 } }
  with_save_review(opts, { "first", "second", "third" }, function(buf, sent, checks)
    local provider = require("koan.provider")
    local complete = provider.complete
    provider.complete = function(_, _, cb)
      cb(nil, vim.json.encode({ issues = {}, padding = string.rep("x", 9000) }))
    end
    coach.on_save(buf)
    h.eq(#checks, 0)
    provider.complete = complete
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "fresh" })
    coach.on_save(buf)
    h.ok(sent[1]:find("L3: fresh", 1, true))
    h.ok(not sent[1]:find("first", 1, true))
    coach.on_save(buf)
    h.ok(sent[2]:find("first", 1, true))
    h.ok(sent[2]:find("second", 1, true))
    h.eq(#checks, 2)
  end)
end

function T.partial_reviews_track_unsent_lines_across_insertions_and_deletions()
  local lines = {}
  for i = 1, 100 do lines[i] = "edited_" .. i .. string.rep("x", 100) end
  with_save_review({ max_context_tokens = 2048, guard = { enabled = false } }, lines, function(buf, sent)
    coach.on_save(buf)
    h.ok(not sent[1]:find(lines[90], 1, true))
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "inserted", "another" })
    vim.api.nvim_buf_set_lines(buf, 80, 81, false, {})
    for _ = 1, 4 do coach.on_save(buf) end
    local all = table.concat(sent, "\n")
    h.ok(all:find("L91: " .. lines[90], 1, true))
    h.ok(not all:find(lines[79], 1, true))
    h.ok(#sent < 5)
  end)
end

function T.oversized_line_does_not_discard_the_rest_of_a_save()
  for _, opts in ipairs({
    { max_context_tokens = 2048, guard = { enabled = false } },
    { guard = { max_context_tokens = 2048 } },
  }) do
    with_save_review(opts, { string.rep("z", 12000), "small change" }, function(buf, sent)
      coach.on_save(buf)
      coach.on_save(buf)
      h.eq(#sent, 1)
      h.ok(sent[1]:find("L2: small change", 1, true))
    end)
  end
end

function T.tight_review_budget_keeps_source_and_compact_ranges()
  local provider = require("koan.provider")
  local orig = provider.complete
  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 10000 do lines[i] = "local total" .. i .. " = 3" end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  config.setup({ max_context_tokens = 2048, review = { every_nth_save = 1 }, guard = { enabled = false } })
  local calls = 0
  provider.complete = function(messages, opts, cb)
    calls = calls + 1
    h.ok(config.estimate_tokens(vim.json.encode(provider.chat_body(messages, opts))) <= 2048)
    local targets = { lines[1], "changed_tail", "large_edit_1", "small_followup" }
    local scopes = { "whole file", "9999-10000", "1-10000", "lines 9999" }
    h.ok(messages[2].content:find(targets[calls], 1, true))
    h.ok(messages[#messages].content:find(scopes[calls], 1, true))
    cb(nil, '{"issues":[]}')
  end
  local ok, err = pcall(function()
    coach.on_save(buf)
    vim.api.nvim_buf_set_lines(buf, 9998, -1, false, { "changed_tail", "return result" })
    coach.on_save(buf)
    for i = 1, #lines do lines[i] = "large_edit_" .. i end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    coach.on_save(buf)
    vim.api.nvim_buf_set_lines(buf, 9998, 9999, false, { "small_followup" })
    coach.on_save(buf)
    h.eq(calls, 4)
  end)
  provider.complete = orig
  reset_state(buf)
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(ok, err)
end

return T
