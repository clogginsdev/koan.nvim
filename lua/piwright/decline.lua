local hints = require("piwright.hints")

local M = {}

M.TEXT = "I won't write it for you. It sticks much better when the code is yours, and you're close."

local PATTERNS = {
  "write .*for me",
  "fix .*for me",
  "do it for me",
  "solve .*for me",
  "implement .*for me",
  "just do it",
  "^%s*just write%f[%A]",
  "can you just write%f[%A]",
  "write the code",
  "write this code",
  "give me the code",
  "show me the code",
  "give me the solution",
  "show me the solution",
  "what'?s the code",
  "what is the code",
}

function M.is_code_request(text)
  if type(text) ~= "string" then
    return false
  end
  local lower = text:lower()
  for _, pat in ipairs(PATTERNS) do
    if lower:find(pat) then
      return true
    end
  end
  return false
end

function M.lines(level)
  level = level or 1
  local next_name = hints.NAMES[math.min(level + 1, #hints.NAMES)]
  return {
    M.TEXT,
    "",
    "Here's what I can do instead:",
    "  <leader>pn  next hint: " .. next_name,
    "  <leader>pe  explain the idea with a docs example",
    "  <leader>pr  review what you have so far",
    "",
    string.format("You're on hint %d of 3 for this one.", level),
  }
end

return M
