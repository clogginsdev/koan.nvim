local h = require("helpers")
local config = require("piwright.config")
local guard = require("piwright.guard")
local subq = require("piwright.subq")

local T = {}

local function with_decide(fn, body)
  local orig = subq.decide
  subq.decide = fn
  local ok, err = pcall(body)
  subq.decide = orig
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
    h.eq(
      got_text,
      "I started to write code for you there, so I held it back. Try <leader>pn for the next hint."
    )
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
    guard.check(CLAMP_FENCE, "file ctx", function(err, flagged)
      check_err, is_code = err, flagged
    end)
    h.eq(check_err, nil)
    h.eq(is_code, true)
    h.eq(decide_calls, 0)

    local run_err, run_text
    guard.run(function(_, on_text)
      on_text(nil, CLAMP_FENCE)
    end, "file ctx", function(err, text)
      run_err, run_text = err, text
    end)
    h.eq(run_err, nil)
    h.eq(
      run_text,
      "I started to write code for you there, so I held it back. Try <leader>pn for the next hint."
    )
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

return T
