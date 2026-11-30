local h = require("helpers")
local steps = require("piwright.steps")

local T = {}

function T.add_next_back_and_need_more()
  local s = steps.new()
  h.eq(s.current, 1)
  h.eq(steps.shown(s), 0)

  steps.add(s, {
    { title = "Step 1", question = "Q1?" },
    { title = "Step 2", question = "Q2?" },
    { title = "Step 3", question = "Q3?" },
  })
  h.eq(steps.shown(s), 3)

  h.eq(steps.next(s), "ok")
  h.eq(s.current, 2)
  h.eq(steps.next(s), "ok")
  h.eq(s.current, 3)

  h.eq(steps.next(s), "need_more")
  h.eq(s.current, 4)

  steps.add(s, {
    { title = "Step 4", question = "Q4?" },
    { title = "Step 5", question = "Q5?" },
  })
  h.eq(steps.shown(s), 5)
  h.eq(s.current, 4)
  h.eq(steps.next(s), "ok")
  h.eq(s.current, 5)

  h.eq(steps.back(s), 4)
  h.eq(steps.back(s), 3)
  h.eq(steps.back(s), 2)
  h.eq(steps.back(s), 1)
  h.eq(steps.back(s), 1)
end

return T
