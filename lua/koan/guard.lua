local config = require("koan.config")

local M = {}

M.QUESTION = "has_code"
M.INSTRUCTIONS = "Does this coaching reply give the user the exact code, fix, or pasteable solution that belongs in the user's file? General or illustrative example code using different names, values, or data, and short official-docs quotes, are allowed and are NOT code for the user's file."
M.CRITERIA = {
  ["true"] = "It contains the exact line(s), function, rewritten line, patch, fix, or pasteable solution meant for the user's file, including a version of the user's own code with the answer filled in.",
  ["false"] = "It only explains, asks guiding questions, quotes official docs, or shows illustrative example code on different names, values, or data that is clearly not meant to be pasted into the user's file.",
}

local HOLD_BACK = "I started to write code that belongs in your file, so I held it back. Try <leader>pn for the next hint."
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

local IGNORE_IDENTIFIERS = {}
for _, word in ipairs({
  "local", "function", "return", "then", "else", "elseif", "end", "for", "while",
  "repeat", "until", "do", "if", "in", "and", "or", "not", "true", "false", "nil",
  "break", "goto", "const", "let", "var", "new", "class", "def", "import", "from",
  "export", "async", "await", "self", "this", "null", "none", "undefined", "string",
  "table", "math", "type", "print", "require", "module", "config", "opts", "args",
  "value", "values", "data", "item", "items", "result", "results", "count", "index",
  "name", "text", "file", "line", "lines", "list", "temp", "test", "example",
  "examples", "foo", "bar", "baz", "obj", "key", "keys", "val", "out", "err",
  "error", "ok", "res", "row", "rows", "num", "str",
}) do
  IGNORE_IDENTIFIERS[word] = true
end

local function norm_line(line)
  return vim.trim((line or ""):gsub("%s+", " "))
end

local function ident_tokens(line)
  local out, seen = {}, {}
  for tok in tostring(line or ""):gmatch("[%a_][%w_]*") do
    local low = tok:lower()
    if #tok >= 2 and not IGNORE_IDENTIFIERS[low] and not seen[low] then
      seen[low] = true
      out[#out + 1] = low
    end
  end
  return out
end

local function declared_names(file_context)
  local names = {}
  local function add(name)
    if type(name) == "string" and #name >= 3 and not IGNORE_IDENTIFIERS[name:lower()] then
      names[name] = true
    end
  end
  for line in tostring(file_context or ""):gmatch("[^\n]+") do
    if not line:match("^%s*```") then
      for name in line:gmatch("local%s+function%s+([%a_][%w_]*)") do
        add(name)
      end
      for name in line:gmatch("%f[%a_]local%s+([%a_][%w_]*)") do
        add(name)
      end
      for name in line:gmatch("%f[%a_]function%s+([%a_][%w_]*)%s*%(") do
        add(name)
      end
      for name in line:gmatch("function%s+[%a_][%w_]*[%.:]([%a_][%w_]*)") do
        add(name)
      end
      for name in line:gmatch("%f[%a_][%a_][%w_]*[%.:]([%a_][%w_]*)%s*=") do
        add(name)
      end
      for _, kw in ipairs({ "const", "let", "var", "def", "class" }) do
        for name in line:gmatch("%f[%a_]" .. kw .. "%s+([%a_][%w_]*)") do
          add(name)
        end
      end
    end
  end
  return names
end

local function reply_code_lines(text)
  local lines = {}
  local src = tostring(text or "")
  local had_fence = false
  for chunk in src:gmatch("```[^\n]*\n(.-)```") do
    had_fence = true
    for line in (chunk .. "\n"):gmatch("([^\n]*)\n") do
      if norm_line(line) ~= "" then
        lines[#lines + 1] = line
      end
    end
  end
  for inline in src:gmatch("`([^`\n]+)`") do
    if M.looks_like_code(inline) then
      lines[#lines + 1] = inline
    end
  end
  if not had_fence then
    for line in src:gmatch("[^\n]+") do
      if line:match("^%s*local%s")
        or line:match("^%s*function%s")
        or line:match("^%s*for%s")
        or line:match("^%s*while%s")
        or line:match("^%s*const%s")
        or line:match("^%s*let%s")
        or line:match("^%s*var%s")
        or line:match("^%s*def%s")
        or line:match("^%s*return%s")
        or line:match(";%s*$")
      then
        lines[#lines + 1] = line
      end
    end
  end
  return lines
end

-- True only when the reply contains new code aimed at the user's file: it uses
-- a declaration from their file (not just a verbatim quote of an existing line)
-- or closely rewrites one of their lines. General example code passes.
function M.targets_file_code(reply, file_context)
  if type(reply) ~= "string" or type(file_context) ~= "string" or file_context == "" then
    return false
  end
  if not M.looks_like_code(reply) then
    return false
  end

  local file_norm = {}
  local file_lines = {}
  for line in (file_context .. "\n"):gmatch("([^\n]*)\n") do
    local normalized = norm_line(line)
    if normalized ~= "" and not normalized:match("^```") then
      file_norm[normalized] = true
      local tokens = ident_tokens(normalized)
      if #tokens >= 2 then
        local token_set = {}
        for _, tok in ipairs(tokens) do
          token_set[tok] = true
        end
        file_lines[#file_lines + 1] = { tokens = token_set }
      end
    end
  end

  local declared = declared_names(file_context)
  for _, raw in ipairs(reply_code_lines(reply)) do
    local normalized = norm_line(raw)
    if normalized ~= "" and not file_norm[normalized] then
      for name in pairs(declared) do
        if normalized:find("%f[%w_]" .. name .. "%f[^%w_]") then
          return true
        end
      end
      local reply_tokens = ident_tokens(normalized)
      if #reply_tokens >= 2 then
        for _, file_line in ipairs(file_lines) do
          local shared = 0
          for _, tok in ipairs(reply_tokens) do
            if file_line.tokens[tok] then
              shared = shared + 1
            end
          end
          if shared >= 2 and shared / #reply_tokens >= 0.6 then
            return true
          end
        end
      end
    end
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

  if M.targets_file_code(reply, file_context) then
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
