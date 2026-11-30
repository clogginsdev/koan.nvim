local config = require("piwright.config")

local M = {}

M.QUESTION = "has_code"
M.INSTRUCTIONS = "Does this coaching reply contain code that belongs in the user's file, i.e. it writes, completes, or fixes the user's own code for them?"
M.CRITERIA = {
  ["true"] = "It contains the user's solution or part of it: code for their file, a rewritten line, or a fix they could paste.",
  ["false"] = "Only explanation, questions, docs quotes, or a general example on different data that does not solve the user's task.",
}

local HOLD_BACK = "I started to write code for you there, so I held it back. Try <leader>pn for the next hint."

function M.state(reply, file_context)
  return "User's file:\n" .. (file_context or "") .. "\n\nCoach reply:\n" .. (reply or "")
end

function M.check(reply, file_context, callback)
  if not config.options.guard.enabled then
    callback(nil, false)
    return
  end

  local subq = require("piwright.subq")
  subq.decide(M.state(reply, file_context), M.QUESTION, M.INSTRUCTIONS, M.CRITERIA, function(err, probability)
    if err then
      callback(err)
      return
    end
    callback(nil, probability >= config.options.guard.threshold)
  end)
end

function M.run(generate, file_context, callback)
  local max_regenerations = config.options.guard.max_regenerations

  local function try_attempt(attempt)
    generate(attempt, function(gen_err, text)
      if gen_err then
        callback(gen_err)
        return
      end

      M.check(text, file_context, function(check_err, is_code)
        if check_err then
          callback(check_err)
          return
        end

        if not is_code then
          callback(nil, text)
          return
        end

        if attempt <= max_regenerations then
          try_attempt(attempt + 1)
        else
          callback(nil, HOLD_BACK)
        end
      end)
    end)
  end

  try_attempt(1)
end

return M
