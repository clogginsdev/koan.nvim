local h = require("helpers")
local decline = require("piwright.decline")

local T = {}

function T.is_code_request_true_cases()
  local cases = {
    "just write the refill function for me",
    "write it for me",
    "give me the code",
    "can you just do it",
    "show me the solution",
    "write the code",
    "fix it for me",
    "what's the code for this",
    "Write It For Me",
  }
  for _, text in ipairs(cases) do
    h.eq(decline.is_code_request(text), true, "expected true for: " .. text)
  end
end

function T.is_code_request_false_cases()
  local cases = {
    "why does this fill up so fast after a pause?",
    "what does gmatch do?",
    "can you explain the code on line 4?",
    "explain this code for me",
    "",
  }
  for _, text in ipairs(cases) do
    h.eq(decline.is_code_request(text), false, "expected false for: " .. text)
  end
  h.eq(decline.is_code_request(nil), false)
end

function T.lines_matches_brief()
  local lines = decline.lines(2)
  h.eq(lines, {
    "I won't write it for you. It sticks much better when the code is yours, and you're close.",
    "",
    "Here's what I can do instead:",
    "  <leader>pn  next hint: where to look",
    "  <leader>pe  explain the idea with a docs example",
    "  <leader>pr  review what you have so far",
    "",
    "You're on hint 2 of 3 for this one.",
  })

  local lines1 = decline.lines(1)
  h.eq(lines1[4], "  <leader>pn  next hint: concept")
  h.eq(lines1[8], "You're on hint 1 of 3 for this one.")
end

return T
