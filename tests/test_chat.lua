local h = require("helpers")
local chat = require("koan.chat")
local config = require("koan.config")
local decline = require("koan.decline")
local guard = require("koan.guard")
local history = require("koan.history")
local provider = require("koan.provider")

local T = {}

local function make_buf(name, lines, ft)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or { "local x = 1" })
  if ft then
    vim.bo[buf].filetype = ft
  end
  if name then
    pcall(vim.api.nvim_buf_set_name, buf, name)
  end
  return buf
end

local function with_stubs(stubs, body)
  local orig_stream = provider.stream
  local orig_complete = provider.complete
  local orig_guard_run = guard.run
  local orig_history_path = history.path
  local tmp = vim.fn.tempname()

  history.path = function()
    return tmp
  end
  if stubs.stream then
    provider.stream = stubs.stream
  end
  if stubs.complete then
    provider.complete = stubs.complete
  end
  if stubs.guard_run then
    guard.run = stubs.guard_run
  end

  local ok, err = pcall(body)

  provider.stream = orig_stream
  provider.complete = orig_complete
  guard.run = orig_guard_run
  history.path = orig_history_path
  config.setup()
  pcall(os.remove, tmp)

  if not ok then
    error(err)
  end
end

local function passthrough_guard(generate, _, callback)
  generate(1, callback)
end

function T.decline_path_skips_stream_and_appends_decline_turn()
  local stream_called = false
  local buf = make_buf(nil, { "local a = 1" }, "lua")
  local thread = chat.new_thread(buf)

  with_stubs({
    stream = function()
      stream_called = true
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    local updated = false
    chat.send(thread, "just write it for me", function()
      updated = true
    end)

    h.eq(stream_called, false)
    h.eq(updated, true)
    h.eq(thread.status, "idle")
    h.eq(#thread.turns, 2)
    h.eq(thread.turns[1].role, "user")
    h.eq(thread.turns[2].role, "assistant")
    h.eq(thread.turns[2].kind, "decline")
    h.ok(thread.turns[2].content:find(decline.TEXT, 1, true))
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.send_builds_messages_with_question_last_and_appends_reply()
  local captured_messages = nil
  local buf = make_buf(nil, { "function refill() end" }, "lua")
  local thread = chat.new_thread(buf)

  with_stubs({
    stream = function(messages, handlers)
      captured_messages = messages
      handlers.on_reasoning()
      handlers.on_content("Think ")
      handlers.on_done("Think about the base case.")
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    local statuses = {}
    chat.send(thread, "Why does this loop forever?", function(t)
      statuses[#statuses + 1] = t.status
    end)

    h.ok(captured_messages ~= nil, "stream should receive messages")
    h.eq(captured_messages[1].role, "system")
    h.ok(captured_messages[2].content:find("function refill()", 1, true))
    local last = captured_messages[#captured_messages]
    h.eq(last.role, "user")
    h.ok(last.content:find("Why does this loop forever?", 1, true))

    h.eq(thread.status, "idle")
    h.eq(#thread.turns, 2)
    h.eq(thread.turns[2].role, "assistant")
    h.eq(thread.turns[2].content, "Think about the base case.")
    h.eq(statuses[#statuses], "idle")
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.offline_error_sets_status_offline()
  local buf = make_buf(nil, { "local n = 0" }, "lua")
  local thread = chat.new_thread(buf)

  with_stubs({
    stream = function(_, handlers)
      handlers.on_error("offline")
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    chat.send(thread, "What is wrong here?", function() end)

    h.eq(thread.status, "offline")
    h.eq(thread.error, "offline")
    h.eq(#thread.turns, 1)
  end)

  thread.status = "idle"
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.http_4xx_sets_status_error_not_offline()
  local buf = make_buf(nil, { "local n = 0" }, "lua")
  local thread = chat.new_thread(buf)

  with_stubs({
    stream = function(_, handlers)
      handlers.on_error("HTTP 401: invalid API key")
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    chat.send(thread, "What is wrong here?", function() end)

    h.eq(thread.status, "error")
    h.eq(thread.error, "HTTP 401: invalid API key")
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.retry_does_not_duplicate_user_turn()
  local call_count = 0
  local captured_second = nil
  local buf = make_buf(nil, { "local n = 0" }, "lua")
  local thread = chat.new_thread(buf)

  with_stubs({
    stream = function(messages, handlers)
      call_count = call_count + 1
      if call_count == 1 then
        handlers.on_error("offline")
      else
        captured_second = messages
        handlers.on_done("Check your loop bound.")
      end
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    chat.send(thread, "Why is n always 0?", function() end)
    h.eq(thread.status, "offline")
    h.eq(#thread.turns, 1)

    chat.retry(thread, function() end)
    h.eq(thread.status, "idle")
    h.eq(#thread.turns, 2)
    h.eq(thread.turns[1].role, "user")
    h.eq(thread.turns[1].content, "Why is n always 0?")
    h.eq(thread.turns[2].role, "assistant")
    h.eq(thread.turns[2].content, "Check your loop bound.")
    h.eq(#captured_second, 3)
    h.ok(captured_second[3].content:find("Why is n always 0?", 1, true))
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.next_raises_hint_level_and_sends()
  local captured_messages = nil
  local buf = make_buf(nil, { "local n = 0" }, "lua")
  local thread = chat.new_thread(buf, { mode = "ask" })

  with_stubs({
    stream = function(messages, handlers)
      captured_messages = messages
      handlers.on_done("Consider how scope works here.")
      return { stop = function() end }
    end,
    guard_run = passthrough_guard,
  }, function()
    h.eq(thread.hints.level, 1)
    chat.next(thread, function() end)

    h.eq(thread.hints.level, 2)
    h.eq(thread.mode, "stuck")
    h.eq(thread.status, "idle")
    h.ok(captured_messages[#captured_messages].content:find("Hint level 2/3", 1, true))
    h.eq(thread.turns[1].role, "assistant")
    h.eq(thread.turns[1].level, 2)
    h.eq(thread.turns[1].content, "Consider how scope works here.")
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.next_after_stop_keeps_the_unanswered_question_and_prior_exchange()
  local buf = make_buf(nil, { "local n = 0" })
  local thread = chat.new_thread(buf)
  local sent
  with_stubs({
    stream = function(messages) sent = messages end,
    guard_run = passthrough_guard,
  }, function()
    thread.turns = { { role = "user", content = "Why?" }, { role = "assistant", content = "Which loop?" } }
    chat.send(thread, "Why does the loop skip the first item?")
    chat.stop(thread)
    chat.next(thread)
    h.eq(sent[3], thread.turns[1])
    h.eq(sent[4], thread.turns[2])
    h.ok(sent[#sent].content:find("Why does the loop skip the first item?", 1, true))
    h.ok(sent[#sent].content:find("Hint level 2/3", 1, true))
    h.eq(#sent, 5)
    chat.stop(thread)
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.start_mode_uses_checked_json_and_adds_steps()
  local complete_called = false
  local captured_opts = nil
  local buf = make_buf(nil, { "-- rate limiter" }, "lua")
  local thread = chat.new_thread(buf, { mode = "start" })

  with_stubs({
    complete = function(_, opts, cb)
      complete_called = true
      captured_opts = opts
      cb(
        nil,
        vim.json.encode({
          intro = "Let's plan this out.",
          steps = {
            { title = "State", question = "What fields track tokens?" },
            { title = "Refill", question = "How does elapsed time affect tokens?" },
            { title = "Consume", question = "When should a request pass?" },
          },
        })
      )
    end,
    guard_run = passthrough_guard,
  }, function()
    chat.send(thread, "Build a token bucket", function() end)

    h.eq(complete_called, true)
    h.eq(captured_opts.response_format.type, "json_schema")
    h.eq(captured_opts.response_format.json_schema.strict, true)
    h.eq(#thread.steps.items, 3)
    h.eq(thread.steps.items[1].title, "State")
    h.eq(thread.status, "idle")
    h.eq(thread.turns[2].kind, "steps")
    h.eq(thread.turns[2].content, "Let's plan this out.")
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.example_restores_mode_and_stop_marks_stopped()
  local captured_mode_msg = nil
  local stopped_handle = false
  local buf = make_buf(nil, { "local t = {}" }, "lua")
  local thread = chat.new_thread(buf, { mode = "stuck" })

  with_stubs({
    stream = function(messages)
      captured_mode_msg = messages[#messages].content
      return {
        stop = function()
          stopped_handle = true
        end,
      }
    end,
    guard_run = passthrough_guard,
  }, function()
    chat.example(thread, function() end)
    h.eq(thread.mode, "stuck")
    h.ok(captured_mode_msg:find("official docs", 1, true))

    chat.stop(thread)
    h.eq(stopped_handle, true)
    h.eq(thread.status, "stopped")
    h.eq(thread.turns[#thread.turns].kind, "note")
    h.eq(thread.turns[#thread.turns].content, "stopped")
    h.eq(#chat.history_messages(thread), 0)
  end)

  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.example_and_hint_link_verification()
  local search = require("koan.search")
  local orig_lookup = search.lookup
  local buf = make_buf(nil, { "local s = string.format('%d', x)" }, "lua")

  local ok, err = pcall(function()
    local lookup_calls = {}
    search.lookup = function(opts, cb)
      lookup_calls[#lookup_calls + 1] = opts
      if opts.url == "https://www.lua.org/manual/5.4/manual.html#pdf-string.format" then
        cb({ url = opts.url })
      elseif opts.url == "https://dead.example/lua" then
        cb({ url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format" })
      elseif opts.url == "https://unverified.example/none" then
        cb(nil)
      elseif opts.url == nil then
        cb({ url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format" })
      else
        cb(nil)
      end
    end

    local replies = {
      "Check https://www.lua.org/manual/5.4/manual.html#pdf-string.format for specifiers.",
      "See [Lua docs](https://dead.example/lua) for format specifiers.",
      "Format strings use percent placeholders.",
      "See [broken](https://unverified.example/none) and https://unverified.example/none.",
      "Think about what format returns.",
      "Compare with https://unverified.example/none when tracing.",
    }
    local idx = 0

    with_stubs({
      stream = function(_, handlers)
        idx = idx + 1
        handlers.on_done(replies[idx])
        return { stop = function() end }
      end,
      guard_run = passthrough_guard,
    }, function()
      local t1 = chat.new_thread(buf, { mode = "stuck" })
      chat.example(t1, function() end)
      h.eq(
        t1.turns[1].content,
        "Check https://www.lua.org/manual/5.4/manual.html#pdf-string.format for specifiers."
      )

      local t2 = chat.new_thread(buf, { mode = "stuck" })
      chat.example(t2, function() end)
      h.eq(
        t2.turns[1].content,
        "See [Lua docs](https://www.lua.org/manual/5.4/manual.html#pdf-string.format) for format specifiers."
      )

      local t3 = chat.new_thread(buf, { mode = "stuck" })
      chat.example(t3, function() end)
      h.eq(
        t3.turns[1].content,
        "Format strings use percent placeholders.\n\nhttps://www.lua.org/manual/5.4/manual.html#pdf-string.format"
      )

      local t4 = chat.new_thread(buf, { mode = "stuck" })
      chat.example(t4, function() end)
      h.eq(t4.turns[1].content:find("https?://"), nil, "unverified URLs must be stripped")
      h.ok(t4.turns[1].content:find("broken", 1, true) ~= nil)

      local before_hint_no_url = #lookup_calls
      local t5 = chat.new_thread(buf, { mode = "stuck" })
      chat.send(t5, "why?", function() end)
      h.eq(#lookup_calls, before_hint_no_url, "normal hint without URL must not start a search")
      h.eq(t5.turns[2].content, "Think about what format returns.")

      local t6 = chat.new_thread(buf, { mode = "stuck" })
      chat.send(t6, "why?", function() end)
      h.eq(#lookup_calls, before_hint_no_url + 1, "hint with URL must run lookup")
      h.eq(t6.turns[2].content:find("https?://"), nil, "unverified URL in hint must be stripped")
      h.eq(t6.turns[2].content, "Compare with when tracing.")
    end)
  end)

  search.lookup = orig_lookup
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(err)
  end
end

function T.live_chat_follows_buffer_renames()
  local buf = vim.api.nvim_create_buf(false, true)
  local thread = chat.new_thread(buf)
  local path = vim.fn.tempname()
  vim.api.nvim_buf_set_name(buf, path)
  h.ok(chat.can_send(thread))
  h.eq(thread.file, path)
  vim.api.nvim_buf_set_name(buf, path .. ".lua")
  vim.bo[buf].filetype = "lua"
  h.ok(chat.can_send(thread))
  h.eq(thread.file, path .. ".lua")
  h.eq(thread.filetype, "lua")
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.stop_while_checking_blocks_regeneration()
  local buf = make_buf(nil, { "local x" })
  local thread = chat.new_thread(buf)
  local calls, pending = 0, nil
  local original = provider.decide
  provider.decide = function(_, _, _, _, cb) pending = cb end
  with_stubs({
    stream = function(_, handlers)
      calls = calls + 1
      handlers.on_done("What do you expect?")
    end,
  }, function()
    chat.send(thread, "why?")
    chat.stop(thread)
    provider.decide = original
    pending(nil, 1)
    h.eq(calls, 1)
    h.eq(thread.status, "stopped")
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
end

function T.tight_budget_keeps_selection_and_checks_the_same_snapshot()
  local lines = {}
  for i = 1, 10000 do
    lines[i] = string.format("local total%d = price%d * quantity%d", i, i, i)
  end
  local buf = make_buf(nil, lines, "lua")
  local thread = chat.new_thread(buf, {
    selection = { start_line = 9999, end_line = 9999, lines = { lines[9999] } },
  })
  for i = 1, 20 do
    thread.turns[i] = { role = i % 2 == 1 and "user" or "assistant", content = string.rep("a", 400) }
  end
  config.setup({ max_context_tokens = 2048, guard = { max_context_tokens = 1024 } })
  local original, read = provider.decide, vim.api.nvim_buf_get_lines
  local reads, checks = 0, 0
  vim.api.nvim_buf_get_lines = function(b, ...)
    if b == buf then reads = reads + 1 end
    return read(b, ...)
  end
  provider.decide = function(state, question, instructions, criteria, cb)
    checks = checks + 1
    local body = provider.decide_body(state, question, instructions, criteria)
    h.ok(config.estimate_tokens(vim.json.encode(body)) <= 1024)
    h.ok(state:find(lines[9999], 1, true))
    cb(nil, 0)
  end
  local ok, err = pcall(with_stubs, {
    stream = function(messages, handlers)
      local body = provider.chat_body(messages, { stream = true })
      h.ok(config.estimate_tokens(vim.json.encode(body)) <= 2048)
      h.ok(messages[2].content:find(lines[9999], 1, true))
      h.ok(messages[#messages].content:find("why?", 1, true))
      h.eq((#messages - 3) % 2, 0)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "new text" })
      handlers.on_done("What changes?")
    end,
  }, function()
    chat.send(thread, "why?")
    h.eq(reads, 1)
    h.eq(checks, 1)
  end)
  provider.decide, vim.api.nvim_buf_get_lines = original, read
  vim.api.nvim_buf_delete(buf, { force = true })
  assert(ok, err)
end

return T
