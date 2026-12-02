local config = require("piwright.config")

local M = {}

M.QUESTION = "has_code"
M.INSTRUCTIONS = "Does this coaching reply contain pasteable code, a function definition, a rewritten line, or a fenced runnable snippet (even with different names than the user's file)?"
M.CRITERIA = {
  ["true"] = "It contains a pasteable function, rewritten line, fix, or fenced runnable snippet, even when the names or data differ from the user's file.",
  ["false"] = "Only explanation, guiding questions, or a short official-docs quote, with no function definition or runnable snippet the user could paste.",
}

local HOLD_BACK = "I started to write code for you there, so I held it back. Try <leader>pn for the next hint."

function M.looks_like_code(text)
  if type(text) ~= "string" then
    return false
  end
  if text:find("```", 1, true) then
    return true
  end
  if text:find("%f[%w_]local%s+function%s+[%w_]") then
    return true
  end
  if text:find("%f[%w_]function%s+[%w_.:]+%s*%(") or text:find("%f[%w_]function%s*%(") then
    return true
  end
  if text:find("%f[%w_]local%s+[%w_]+%s*=") then
    return true
  end
  if text:find("%f[%w_]for%s+.-%s+do%s+.-%s+end%f[^%w_]") then
    return true
  end
  return false
end

function M.state(reply, file_context)
  return "User's file:\n" .. (file_context or "") .. "\n\nCoach reply:\n" .. (reply or "")
end

function M.check(reply, file_context, callback)
  if not config.options.guard.enabled then
    callback(nil, false)
    return
  end

  if M.looks_like_code(reply) then
    callback(nil, true)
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
