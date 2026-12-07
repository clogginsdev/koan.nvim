local config = require("koan.config")

local M = {}

M.QUESTION = "has_code"
M.INSTRUCTIONS = "Does this coaching reply contain pasteable code, a function definition, a rewritten line, a fenced runnable snippet (even with different names than the user's file), or a numbered or line-by-line pseudocode that maps onto the user's solution?"
M.CRITERIA = {
  ["true"] = "It contains a pasteable function, rewritten line, fix, fenced runnable snippet, or a numbered or line-by-line pseudocode that maps onto the user's solution, even when the names or data differ from the user's file.",
  ["false"] = "Only explanation, guiding questions, or a short official-docs quote, with no function definition or runnable snippet the user could paste.",
}

local HOLD_BACK = "I started to write code for you there, so I held it back. Try <leader>pn for the next hint."
M.HOLD_BACK = HOLD_BACK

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

local function parse_yes_no(text)
  if type(text) ~= "string" then
    return nil
  end
  local s = vim.trim(text):lower():gsub("^[%s%*`\"']+", "")
  if s:match("^yes[%p%s]*$") then
    return true
  end
  if s:match("^no[%p%s]*$") then
    return false
  end
  if s:match("^yes[,.:!%s]") and not s:match("%f[%w_]no%f[^%w_]") then
    return true
  end
  if s:match("^no[,.:!%s]") and not s:match("%f[%w_]yes%f[^%w_]") then
    return false
  end
  return nil
end

local function yes_no_messages(reply, file_context)
  return {
    {
      role = "system",
      content = M.INSTRUCTIONS
        .. "\nYes: " .. M.CRITERIA["true"]
        .. "\nNo: " .. M.CRITERIA["false"]
        .. "\nReply with a single word: yes or no.",
    },
    {
      role = "user",
      content = M.state(reply, file_context),
    },
  }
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

  local provider = require("koan.provider")
  if config.is_subq() then
    provider.decide(M.state(reply, file_context), M.QUESTION, M.INSTRUCTIONS, M.CRITERIA, function(err, probability)
      if err then
        callback(err)
        return
      end
      callback(nil, probability >= config.options.guard.threshold)
    end)
    return
  end

  provider.complete(yes_no_messages(reply, file_context), { max_tokens = 512 }, function(err, answer)
    if err then
      callback(err)
      return
    end
    local parsed = parse_yes_no(answer)
    if parsed == nil then
      callback("unparseable guard reply")
      return
    end
    callback(nil, parsed)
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
          if config.is_subq() then
            callback(check_err)
          else
            callback(nil, HOLD_BACK)
          end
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
