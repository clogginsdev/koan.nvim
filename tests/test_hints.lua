local h = require("helpers")
local hints = require("piwright.hints")

local T = {}

function T.progression_caps_and_floors()
  local s = hints.new()
  h.eq(s.level, 1)
  h.eq(hints.is_locked(s, 1), false)
  h.eq(hints.is_locked(s, 2), true)
  h.eq(hints.is_locked(s, 3), true)

  h.eq(hints.next(s), 2)
  h.eq(hints.is_locked(s, 2), false)
  h.eq(hints.is_locked(s, 3), true)

  h.eq(hints.next(s), 3)
  h.eq(hints.is_locked(s, 3), false)

  h.eq(hints.next(s), 3)
  h.eq(s.level, 3)

  h.eq(hints.back(s), 2)
  h.eq(hints.back(s), 1)
  h.eq(hints.back(s), 1)
  h.eq(s.level, 1)
end

function T.labels_bars_and_headers()
  h.eq(hints.label(1), "Hint 1/3")
  h.eq(hints.label(3), "Hint 3/3")

  h.eq(hints.bar(1), "■□□")
  h.eq(hints.bar(2), "■■□")
  h.eq(hints.bar(3), "■■■")

  local s = hints.new()
  h.eq(hints.header(s, 1), "Hint 1/3 · question")
  h.eq(hints.header(s, 2), "Hint 2/3 · concept · locked")
  h.eq(hints.header(s, 3), "Hint 3/3 · where to look · locked")

  hints.next(s)
  h.eq(hints.header(s, 2), "Hint 2/3 · concept")
  h.eq(hints.header(s, 3), "Hint 3/3 · where to look · locked")

  hints.next(s)
  h.eq(hints.header(s, 3), "Hint 3/3 · where to look")
end

return T
