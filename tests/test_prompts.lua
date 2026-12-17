local h = require("helpers")
local config = require("koan.config")
local prompts = require("koan.prompts")
local decline = require("koan.decline")

local T = {}

function T.system_contains_rules_and_decline_text()
  local sys = prompts.system()
  h.ok(sys:find("coach", 1, true), "must state coach role")
  h.ok(sys:find(decline.TEXT, 1, true), "must include exact decline.TEXT")
  h.ok(sys:find("MDN", 1, true), "must mention MDN")
  h.ok(sys:find("example code", 1, true), "must allow illustrative example code")
  h.ok(sys:find("different names", 1, true), "must tell the model to vary example names or data")
  h.ok(sys:find("belongs in the user's file", 1, true), "must still forbid code for the user's file")
end

function T.messages_order_with_history_and_selection()
  local msgs = prompts.messages({
    path = "src/rateLimiter.ts",
    filetype = "typescript",
    text = "function refill() {}",
    selection = { start_line = 34, end_line = 39, text = "tokens += elapsed" },
    history = {
      { role = "user", content = "first q" },
      { role = "assistant", content = "first a" },
    },
    mode = "stuck",
    level = 2,
    question = "why does it jump?",
  })

  h.eq(#msgs, 5)
  h.eq(msgs[1], { role = "system", content = prompts.system() })
  h.eq(msgs[2].role, "user")
  h.eq(
    msgs[2].content,
    "File: src/rateLimiter.ts (typescript)\n"
      .. "The user is asking about ONLY these selected lines 34-39:\n"
      .. "```typescript\ntokens += elapsed\n```\n"
      .. "The rest of the file is background, not the question's focus:\n"
      .. "```typescript\nfunction refill() {}\n```"
  )
  h.eq(msgs[3], { role = "user", content = "first q" })
  h.eq(msgs[4], { role = "assistant", content = "first a" })
  h.eq(msgs[5].role, "user")
  h.eq(
    msgs[5].content,
    prompts.mode_instruction("stuck", 2)
      .. "\nThe question is about the selected lines 34-39 only.\n\nwhy does it jump?"
  )
end

function T.selection_focuses_selected_lines_and_last_message()
  local msgs = prompts.messages({
    path = "lua/koan/hints.lua",
    filetype = "lua",
    text = "local M = {}\nfunction M.new() return { level = 1 } end\nfunction M.next(h) end",
    selection = { start_line = 5, end_line = 8, text = "function M.new() return { level = 1 } end" },
    mode = "ask",
    question = "what does this do?",
  })

  h.eq(#msgs, 3)
  local ctx = msgs[2].content
  h.ok(ctx:find("lua/koan/hints.lua", 1, true), "path must be in file-context message")
  h.ok(ctx:find("5-8", 1, true), "line range must be in file-context message")
  h.ok(ctx:find("function M.new() return { level = 1 } end", 1, true), "selection text must be in file-context message")
  local sel_pos = ctx:find("ONLY these selected lines 5-8", 1, true)
  local bg_pos = ctx:find("background, not the question's focus", 1, true)
  h.ok(sel_pos and bg_pos and sel_pos < bg_pos, "selection must lead before background file")

  local last = msgs[3].content
  h.ok(
    last:find("The question is about the selected lines 5-8 only.\n\nwhat does this do?", 1, true),
    "last message must state the question is about selected lines only"
  )
end

function T.followup_keeps_the_question_and_all_its_hints()
  local history = {
    { role = "user", content = "Why does it jump?" },
    { role = "assistant", content = "Which branch runs?" },
    { role = "assistant", content = "Look at the boundary." },
  }
  local messages = prompts.messages({ text = "return n", history = history, question = "Which boundary?" }, {})
  h.eq(vim.list_slice(messages, 3, 5), history)
end

function T.messages_without_selection_or_question()
  local msgs = prompts.messages({
    path = "app.lua",
    filetype = "lua",
    text = "local x = 1",
    mode = "start",
    question = "",
  })

  h.eq(#msgs, 3)
  h.eq(msgs[1].role, "system")
  h.eq(msgs[2].content, "File: app.lua\n```lua\nlocal x = 1\n```")
  h.eq(msgs[3], { role = "user", content = prompts.mode_instruction("start") })
  h.eq(msgs[3].content:find("selected lines", 1, true), nil)
end

function T.mode_instructions_cover_all_modes()
  h.ok(prompts.mode_instruction("stuck", 1):find("question", 1, true))
  h.ok(prompts.mode_instruction("stuck", 2):find("concept", 1, true))
  h.ok(prompts.mode_instruction("stuck", 3):find("where to look", 1, true))
  h.ok(prompts.mode_instruction("stuck", 1):find("only this level", 1, true))
  h.ok(prompts.mode_instruction("start"):find("first 3 steps", 1, true))
  h.ok(prompts.mode_instruction("more_steps"):find("next 3 steps", 1, true))
  h.ok(prompts.mode_instruction("example"):find("official docs", 1, true))
  h.ok(prompts.mode_instruction("example"):find("example code", 1, true))
  h.ok(prompts.mode_instruction("example"):find("different names", 1, true))
  h.ok(prompts.mode_instruction("ask") ~= "")
end

function T.trims_file_context_from_end_when_over_max_context_tokens()
  config.setup({ max_context_tokens = 200 })
  local big_body = "HEAD_MARKER\n" .. string.rep("local line = 1234567890\n", 80) .. "TAIL_MARKER"
  local msgs = prompts.messages({
    path = "big.lua",
    filetype = "lua",
    text = big_body,
    mode = "ask",
    question = "Why does this fail?",
  })

  h.eq(#msgs, 3)
  h.eq(msgs[1], { role = "system", content = prompts.system() })
  h.eq(msgs[3].role, "user")
  h.ok(msgs[3].content:find("Why does this fail?", 1, true) ~= nil)
  h.ok(msgs[2].content:find("HEAD_MARKER", 1, true) ~= nil, "start of file context should be kept")
  h.eq(msgs[2].content:find("TAIL_MARKER", 1, true), nil, "end of file context should be trimmed")
  h.ok(vim.endswith(msgs[2].content, "…"), "trimmed context should end with ellipsis")

  local total = 0
  for _, m in ipairs(msgs) do
    total = total + config.estimate_tokens(m.content)
  end
  h.ok(total <= 200, "trimmed messages must stay within max_context_tokens")

  config.setup()
end

function T.drops_oldest_history_when_file_context_alone_is_over_limit()
  config.setup({ max_context_tokens = 200 })
  local long_turn = string.rep("history detail ", 40)
  local msgs = prompts.messages({
    path = "big.lua",
    filetype = "lua",
    text = string.rep("local line = 1234567890\n", 40),
    history = {
      { role = "user", content = "OLDEST " .. long_turn },
      { role = "assistant", content = "MIDDLE " .. long_turn },
      { role = "user", content = "NEWEST " .. long_turn },
    },
    mode = "ask",
    question = "Why does this fail?",
  })

  local joined = table.concat(vim.tbl_map(function(m) return m.content end, msgs), "\n")
  h.eq(joined:find("OLDEST", 1, true), nil, "oldest history turn should be dropped first")
  h.ok(joined:find("NEWEST", 1, true) ~= nil or joined:find("Why does this fail?", 1, true) ~= nil)
  h.eq(msgs[1].role, "system")
  h.eq(msgs[#msgs].role, "user")

  local total = 0
  for _, m in ipairs(msgs) do
    total = total + config.estimate_tokens(m.content)
  end
  h.ok(total <= 200, "messages must stay within max_context_tokens")

  config.setup()
end

return T
