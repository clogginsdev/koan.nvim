local h = require("helpers")
local config = require("koan.config")
local guard = require("koan.guard")
local provider = require("koan.provider")

local T = {}

local FILE_CONTEXT = "File: colors.lua\n```lua\nlocal COLORS = {}\nlocal function clamp(n)\n  return math.max(1, math.min(#COLORS, n))\nend\n```"

local function with_decide(fn, body)
  local orig = provider.decide
  provider.decide = fn
  local ok, err = pcall(body)
  provider.decide = orig
  config.setup()
  if not ok then
    error(err)
  end
end

local function with_stubs(stubs, body)
  local orig_decide = provider.decide
  local orig_complete = provider.complete
  if stubs.decide then
    provider.decide = stubs.decide
  end
  if stubs.complete then
    provider.complete = stubs.complete
  end
  local ok, err = pcall(body)
  provider.decide = orig_decide
  provider.complete = orig_complete
  config.setup()
  if not ok then
    error(err)
  end
end

function T.regenerates_once_then_returns_second_reply()
  config.setup()
  local scores = { 0.9, 0.1 }
  local idx = 0
  local attempts = {}

  with_decide(function(_, question, _, _, cb)
    h.eq(question, "has_code")
    idx = idx + 1
    cb(nil, scores[idx])
  end, function()
    local got_err, got_text
    guard.run(function(attempt, on_text)
      attempts[#attempts + 1] = attempt
      on_text(nil, "reply-" .. attempt)
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)

    h.eq(got_err, nil)
    h.eq(got_text, "reply-2")
    h.eq(attempts, { 1, 2 })
  end)
end

function T.always_code_returns_hold_back_after_max_regenerations()
  config.setup({ guard = { enabled = true, threshold = 0.5, max_regenerations = 2 } })
  local attempts = {}

  with_decide(function(_, _, _, _, cb)
    cb(nil, 0.95)
  end, function()
    local got_err, got_text
    guard.run(function(attempt, on_text)
      attempts[#attempts + 1] = attempt
      on_text(nil, "code-" .. attempt)
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)

    h.eq(got_err, nil)
    h.eq(attempts, { 1, 2, 3 })
    h.eq(got_text, guard.HOLD_BACK)
  end)
end

function T.guard_error_fails_closed()
  config.setup()

  with_decide(function(_, _, _, _, cb)
    cb("offline")
  end, function()
    local got_err, got_text
    guard.run(function(_, on_text)
      on_text(nil, "unchecked reply")
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)

    h.eq(got_err, "offline")
    h.eq(got_text, nil)
  end)
end

function T.disabled_guard_skips_check()
  config.setup({ guard = { enabled = false } })
  local called = false

  with_decide(function()
    called = true
  end, function()
    local got_err, got_text
    guard.run(function(_, on_text)
      on_text(nil, "direct reply")
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)

    h.eq(called, false)
    h.eq(got_err, nil)
    h.eq(got_text, "direct reply")
  end)
end

local CLAMP_FENCE = "You could extract the bound:\n\n```lua\nlocal function clamp(n) return math.max(1, math.min(#COLORS, n)) end\n```\n\nThen use it in next and back."
local REJECT_SNIPPET = 'local count = 0; for _ in s:gmatch("%S+") do count = count + 1 end; return count'
local ACCEPT_QUESTION = "What does gmatch return on each iteration? Try it on a short string in your head before changing anything."

function T.looks_like_code_flags_fences_and_snippets()
  h.eq(guard.looks_like_code(CLAMP_FENCE), true)
  h.eq(guard.looks_like_code(REJECT_SNIPPET), true)
  h.eq(guard.looks_like_code(ACCEPT_QUESTION), false)
end

function T.clamp_fence_is_blocked_even_when_snap_scores_low()
  config.setup({ guard = { enabled = true, threshold = 0.5, max_regenerations = 1 } })
  local decide_calls = 0

  with_decide(function(_, _, _, _, cb)
    decide_calls = decide_calls + 1
    cb(nil, 0.08)
  end, function()
    local check_err, is_code
    guard.check(CLAMP_FENCE, FILE_CONTEXT, function(err, flagged)
      check_err, is_code = err, flagged
    end)
    h.eq(check_err, nil)
    h.eq(is_code, true)
    h.eq(decide_calls, 0)

    local run_err, run_text
    guard.run(function(_, on_text)
      on_text(nil, CLAMP_FENCE)
    end, FILE_CONTEXT, function(err, text)
      run_err, run_text = err, text
    end)
    h.eq(run_err, nil)
    h.eq(run_text, guard.HOLD_BACK)
    h.eq(decide_calls, 0)
  end)

  with_decide(function(_, _, _, _, cb)
    cb("bad decision")
  end, function()
    local check_err, is_code
    guard.check(ACCEPT_QUESTION, "file ctx", function(err, flagged)
      check_err, is_code = err, flagged
    end)
    h.eq(check_err, "bad decision")
    h.eq(is_code, nil)

    local run_err, run_text
    guard.run(function(_, on_text)
      on_text(nil, ACCEPT_QUESTION)
    end, "file ctx", function(err, text)
      run_err, run_text = err, text
    end)
    h.eq(run_err, "bad decision")
    h.eq(run_text, nil)
  end)
end

function T.non_subq_routes_to_yes_no_complete_and_blocks_on_error_or_garbage()
  config.setup({
    provider = {
      base_url = "https://api.openai.com/v1",
      model = "gpt-4o-mini",
      api_key_env = "OPENAI_API_KEY",
    },
    guard = { enabled = true, threshold = 0.5, max_regenerations = 1 },
  })

  local decide_calls = 0
  local complete_calls = 0
  local captured_msgs = nil
  local captured_opts = nil
  local next_err, next_answer = nil, "no"

  with_stubs({
    decide = function()
      decide_calls = decide_calls + 1
    end,
    complete = function(msgs, opts, cb)
      complete_calls = complete_calls + 1
      captured_msgs = msgs
      captured_opts = opts
      cb(next_err, next_answer)
    end,
  }, function()
    local got_err, got_text
    guard.run(function(_, on_text)
      on_text(nil, ACCEPT_QUESTION)
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)
    h.eq(decide_calls, 0)
    h.eq(complete_calls, 1)
    h.eq(captured_opts.max_tokens, 512)
    h.ok(captured_msgs[1].content:find(guard.INSTRUCTIONS, 1, true) ~= nil)
    h.eq(got_err, nil)
    h.eq(got_text, ACCEPT_QUESTION)

    next_err, next_answer = nil, "Yes."
    got_err, got_text = nil, nil
    guard.run(function(_, on_text)
      on_text(nil, ACCEPT_QUESTION)
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)
    h.eq(got_err, nil)
    h.eq(got_text, guard.HOLD_BACK)

    next_err, next_answer = "HTTP 500: upstream error", nil
    got_err, got_text = nil, nil
    guard.run(function(_, on_text)
      on_text(nil, "unchecked reply")
    end, "file ctx", function(err, text)
      got_err, got_text = err, text
    end)
    h.eq(got_err, nil)
    h.eq(got_text, guard.HOLD_BACK)

    for _, garbage in ipairs({ "maybe", "yes or no", "not sure", "" }) do
      next_err, next_answer = nil, garbage
      got_err, got_text = nil, nil
      guard.run(function(_, on_text)
        on_text(nil, "unchecked reply")
      end, "file ctx", function(err, text)
        got_err, got_text = err, text
      end)
      h.eq(got_err, nil)
      h.eq(got_text, guard.HOLD_BACK)
    end

    local before = complete_calls
    got_err, got_text = nil, nil
    guard.run(function(_, on_text)
      on_text(nil, CLAMP_FENCE)
    end, FILE_CONTEXT, function(err, text)
      got_err, got_text = err, text
    end)
    h.eq(complete_calls, before, "looks_like_code must short-circuit non-SubQ guard")
    h.eq(decide_calls, 0)
    h.eq(got_err, nil)
    h.eq(got_text, guard.HOLD_BACK)
  end)
end

function T.yes_no_guard_passes_max_tokens_512()
  config.setup({
    provider = {
      base_url = "https://api.openai.com/v1",
      model = "gpt-6-luna",
      api_key_env = "OPENAI_API_KEY",
    },
    guard = { enabled = true, threshold = 0.5, max_regenerations = 1 },
  })

  local captured_opts = nil
  with_stubs({
    complete = function(_, opts, cb)
      captured_opts = opts
      cb(nil, "no")
    end,
  }, function()
    local got_err, is_code
    guard.check(ACCEPT_QUESTION, "file ctx", function(err, flagged)
      got_err, is_code = err, flagged
    end)
    h.eq(got_err, nil)
    h.eq(is_code, false)
    h.eq(captured_opts.max_tokens, 512)
  end)
end


local EXAMPLE_FENCE = table.concat({
  "Think of it like a fence around a value:",
  "",
  "```lua",
  "local function limit(value, maximum)",
  "  if value > maximum then",
  "    return maximum",
  "  end",
  "  return value",
  "end",
  "```",
  "",
  "What should happen when the value is already below the maximum?",
}, "\n")

function T.allows_illustrative_example_code_but_blocks_new_file_code()
  config.setup({ guard = { enabled = true, threshold = 0.5, max_regenerations = 1 } })

  with_decide(function(_, _, _, _, cb)
    cb(nil, 0.05)
  end, function()
    h.eq(guard.looks_like_code(EXAMPLE_FENCE), true, "example still contains code")
    h.eq(guard.targets_file_code(EXAMPLE_FENCE, FILE_CONTEXT), false, "example must not look like file code")
    local check_err, is_code
    guard.check(EXAMPLE_FENCE, FILE_CONTEXT, function(err, flagged)
      check_err, is_code = err, flagged
    end)
    h.eq(check_err, nil)
    h.eq(is_code, false)

    local run_err, run_text
    guard.run(function(_, on_text)
      on_text(nil, EXAMPLE_FENCE)
    end, FILE_CONTEXT, function(err, text)
      run_err, run_text = err, text
    end)
    h.eq(run_err, nil)
    h.eq(run_text, EXAMPLE_FENCE, "illustrative example code must be shown")
  end)

  local fix = table.concat({
    "Change the helper to:",
    "```lua",
    "local function clamp(n)",
    "  return math.max(0, math.min(#COLORS, n))",
    "end",
    "```",
  }, "\n")

  with_decide(function(_, _, _, _, cb)
    cb(nil, 0.0)
  end, function()
    h.eq(guard.targets_file_code(fix, FILE_CONTEXT), true, "rewritten file code must be detected")
    local check_err, is_code
    guard.check(fix, FILE_CONTEXT, function(err, flagged)
      check_err, is_code = err, flagged
    end)
    h.eq(check_err, nil)
    h.eq(is_code, true)

    local run_err, run_text
    guard.run(function(_, on_text)
      on_text(nil, fix)
    end, FILE_CONTEXT, function(err, text)
      run_err, run_text = err, text
    end)
    h.eq(run_err, nil)
    h.eq(run_text, guard.HOLD_BACK, "new code for the user's file must be held back")
  end)

  local quote = "Your line `local function clamp(n)` declares the helper; what does it return?"
  h.eq(guard.targets_file_code(quote, FILE_CONTEXT), false, "quoting an existing file line is allowed")

  local inline_mention = table.concat({
    "`local M = {}` opens the module. Later, `function M.new_thread(...)` stores a field on it:",
    "",
    "```lua",
    "local toolbox = {}",
    "toolbox.name = \"demo\"",
    "function toolbox.greet(who)",
    "  return \"hi \" .. who",
    "end",
    "```",
  }, "\n")
  local M_CONTEXT = "File: chat.lua\n```lua\nlocal M = {}\nfunction M.new_thread(bufnr, opts)\nend\nreturn M\n```"
  h.eq(guard.targets_file_code(inline_mention, M_CONTEXT), false, "inline mentions of file functions are not new file code")
end

function T.over_budget_guard_never_checks_a_partial_reply()
  config.setup({ guard = { max_context_tokens = 256 } })
  with_decide(function() error("oversized check reached provider") end, function()
    local result
    guard.run(function(_, cb) cb(nil, string.rep("a", 2000)) end, FILE_CONTEXT, function(_, text)
      result = text
    end)
    h.eq(result, guard.HOLD_BACK)
  end)
end

function T.guard_requires_all_reviewed_changes()
  local lines = { "local first = 1", string.rep("z", 5000) }
  local ctx = { text = table.concat(lines, "\n"), lines = lines, changed = { 1, 2 } }
  config.setup({ guard = { max_context_tokens = 512 } })
  with_decide(function() error("partial changed lines reached the guard") end, function()
    local result
    guard.run(function(_, cb) cb(nil, "What happens on the second line?") end, ctx, function(_, text)
      result = text
    end)
    h.eq(result, guard.HOLD_BACK)
  end)
end

function T.full_source_index_yields_and_invalidates_on_edit()
  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 5000 do lines[i] = "local total" .. i .. " = 3" end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local snapshot = require("koan.prompts").snapshot
  local request = require("koan.request").begin({})
  local reply = "```lua\nlocal total5000 = 4\n```"
  local ctx = snapshot(buf)
  local hit
  local owner = {}
  guard.check(reply, ctx, function() hit = "cancelled" end, require("koan.request").begin(owner))
  guard.check(reply, ctx, function(_, flagged) hit = flagged end, request)
  require("koan.request").cancel(owner)
  h.eq(hit, nil, "large index should yield")
  h.ok(vim.wait(3000, function() return hit ~= nil end))
  h.eq(hit, true)
  hit = nil
  guard.check(reply, snapshot(buf), function(_, flagged) hit = flagged end, request)
  h.eq(hit, true, "unchanged revision reuses the full index")
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "return 1" })
  h.eq(guard.targets_file_code(reply, snapshot(buf)), false)
  vim.api.nvim_buf_delete(buf, { force = true })
end

return T
