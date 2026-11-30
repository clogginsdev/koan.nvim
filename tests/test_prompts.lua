local h = require("helpers")
local prompts = require("piwright.prompts")
local decline = require("piwright.decline")

local T = {}

function T.system_contains_rules_and_decline_text()
  local sys = prompts.system()
  h.ok(sys:find("coach", 1, true), "must state coach role")
  h.ok(sys:find(decline.TEXT, 1, true), "must include exact decline.TEXT")
  h.ok(sys:find("MDN", 1, true), "must mention MDN")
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
    "File: src/rateLimiter.ts\n```typescript\nfunction refill() {}\n```\nSelected lines 34-39:\n```\ntokens += elapsed\n```"
  )
  h.eq(msgs[3], { role = "user", content = "first q" })
  h.eq(msgs[4], { role = "assistant", content = "first a" })
  h.eq(msgs[5].role, "user")
  h.eq(msgs[5].content, prompts.mode_instruction("stuck", 2) .. "\n\nwhy does it jump?")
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
end

function T.mode_instructions_cover_all_modes()
  h.ok(prompts.mode_instruction("stuck", 1):find("question", 1, true))
  h.ok(prompts.mode_instruction("stuck", 2):find("concept", 1, true))
  h.ok(prompts.mode_instruction("stuck", 3):find("where to look", 1, true))
  h.ok(prompts.mode_instruction("stuck", 1):find("only this level", 1, true))
  h.ok(prompts.mode_instruction("start"):find("first 3 steps", 1, true))
  h.ok(prompts.mode_instruction("more_steps"):find("next 3 steps", 1, true))
  h.ok(prompts.mode_instruction("example"):find("official docs", 1, true))
  h.ok(prompts.mode_instruction("ask") ~= "")
end

return T
