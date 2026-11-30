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

return T
