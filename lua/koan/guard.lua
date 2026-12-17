local config = require("koan.config")
local prompts = require("koan.prompts")

local M = {}

M.QUESTION = "has_code"
M.INSTRUCTIONS = "Does this coaching reply give the user the exact code, fix, or pasteable solution that belongs in the user's file? General or illustrative example code using different names, values, or data, and short official-docs quotes, are allowed and are NOT code for the user's file."
M.CRITERIA = {
  ["true"] = "It contains the exact line(s), function, rewritten line, patch, fix, or pasteable solution meant for the user's file, including a version of the user's own code with the answer filled in.",
  ["false"] = "It only explains, asks guiding questions, quotes official docs, or shows illustrative example code on different names, values, or data that is clearly not meant to be pasted into the user's file.",
}

local HOLD_BACK = "I started to write code that belongs in your file, so I held it back. Try <leader>pn for the next hint."
M.HOLD_BACK = HOLD_BACK
M.CONTEXT_TOO_SMALL = "guard context too small"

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

local function add_declarations(names, line)
  local function add(name)
    if type(name) == "string" and #name >= 3 and not IGNORE_IDENTIFIERS[name:lower()] then
      names[name] = true
    end
  end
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

local indexes = {}
local building = {}
local MAX_INDEXES = 4

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("KoanGuard", { clear = true }),
  callback = function(args)
    building[args.buf] = nil
    for i = #indexes, 1, -1 do
      if indexes[i].bufnr == args.buf then
        table.remove(indexes, i)
      end
    end
  end,
})

local function index_line(index, line, row)
  local normalized = norm_line(line)
  if normalized == "" or normalized:match("^```") then
    return
  end
  index.exact[normalized] = true
  add_declarations(index.names, line)
  local tokens = ident_tokens(normalized)
  if #tokens >= 2 then
    for _, token in ipairs(tokens) do
      local rows = index.rows[token]
      if not rows then
        rows = {}
        index.rows[token] = rows
      end
      rows[#rows + 1] = row
    end
  end
end

local function source_index(ctx, callback, request)
  local raw = type(ctx) == "string"
  for _, index in ipairs(indexes) do
    if (raw and index.raw == ctx) or (not raw and ctx.tick and index.bufnr == ctx.bufnr and index.tick == ctx.tick) then
      callback(index)
      return
    end
  end

  -- Multiple replies can arrive while a large revision is being indexed.
  local buf = request and not raw and ctx.tick and ctx.bufnr
  local waiter = { request = request, callback = callback }
  local pending = buf and building[buf]
  if pending and pending.tick == ctx.tick then
    pending[#pending + 1] = waiter
    return
  end
  local waiters = { waiter }
  if buf then
    waiters.tick = ctx.tick
    building[buf] = waiters
  end
  local function release()
    if buf and building[buf] == waiters then
      building[buf] = nil
    end
  end
  local lines = raw and vim.split(ctx, "\n", { plain = true }) or ctx.lines
  local index = { exact = {}, names = {}, rows = {} }
  local row = 1
  local function chunk()
    for i = #waiters, 1, -1 do
      if waiters[i].request and not waiters[i].request.active() then
        table.remove(waiters, i)
      end
    end
    if #waiters == 0 then
      release()
      return
    end
    local deadline = vim.uv.hrtime() + 2000000
    while row <= #lines do
      index_line(index, lines[row], row)
      row = row + 1
      if request and row % 16 == 0 and vim.uv.hrtime() >= deadline then
        vim.schedule(chunk)
        return
      end
    end
    release()
    if raw then
      index.raw = ctx
    elseif ctx.tick and vim.api.nvim_buf_is_loaded(ctx.bufnr) and vim.api.nvim_buf_get_changedtick(ctx.bufnr) == ctx.tick then
      index.bufnr, index.tick = ctx.bufnr, ctx.tick
    end
    if index.raw or index.bufnr then
      for i = #indexes, 1, -1 do
        if indexes[i].bufnr == index.bufnr then
          table.remove(indexes, i)
        end
      end
      table.insert(indexes, 1, index)
      indexes[MAX_INDEXES + 1] = nil
    end
    for _, listener in ipairs(waiters) do
      if not listener.request or listener.request.active() then
        listener.callback(index)
      end
    end
  end
  chunk()
end

local function matches(reply, index)
  for _, raw in ipairs(reply_code_lines(reply)) do
    local normalized = norm_line(raw)
    if normalized ~= "" and not index.exact[normalized]
      and not normalized:find("...", 1, true) and not normalized:find("…", 1, true) then
      for name in normalized:gmatch("[%w_]+") do
        if index.names[name] then
          return true
        end
      end
      local tokens = ident_tokens(normalized)
      local counts = {}
      for _, token in ipairs(tokens) do
        for _, row in ipairs(index.rows[token] or {}) do
          counts[row] = (counts[row] or 0) + 1
          if counts[row] >= 2 and counts[row] / #tokens >= 0.6 then
            return true
          end
        end
      end
    end
  end
  return false
end

function M.targets_file_code(reply, ctx)
  if not ctx or ctx == "" or not M.looks_like_code(reply) then
    return false
  end
  local hit
  source_index(ctx, function(index) hit = matches(reply, index) end)
  return hit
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

function M.file_budget(reply)
  local provider = require("koan.provider")
  local limit = config.options.guard.max_context_tokens or math.min(config.max_context_tokens(), 128000)
  local envelope = config.is_subq()
      and provider.decide_body(M.state(reply, ""), M.QUESTION, M.INSTRUCTIONS, M.CRITERIA)
    or provider.chat_body(yes_no_messages(reply, ""), { max_tokens = 512 })
  return limit * 4 - #vim.json.encode(envelope)
end

local function model_check(reply, ctx, callback)
  local provider = require("koan.provider")
  local bytes = M.file_budget(reply)
  local file_context, truncated_at = prompts.bounded_file(ctx, bytes, true)
  if bytes < 0 or truncated_at or not prompts.has_focus(ctx, file_context) then
    callback(M.CONTEXT_TOO_SMALL)
    return
  end

  if config.is_subq() then
    return provider.decide(M.state(reply, file_context), M.QUESTION, M.INSTRUCTIONS, M.CRITERIA, function(err, probability)
      if err then
        callback(err)
        return
      end
      callback(nil, probability >= config.options.guard.threshold)
    end)
  end

  return provider.complete(yes_no_messages(reply, file_context), { max_tokens = 512 }, function(err, answer)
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

function M.check(reply, ctx, callback, request)
  if not config.options.guard.enabled then
    callback(nil, false)
    return
  end
  ctx = ctx or ""
  local function check_model()
    local job = model_check(reply, ctx, callback)
    if request then
      request.track(job)
    end
  end
  if not M.looks_like_code(reply) then
    check_model()
    return
  end
  source_index(ctx, function(index)
    if matches(reply, index) then
      callback(nil, true)
    else
      check_model()
    end
  end, request)
end

function M.run(generate, file_context, callback, request)
  local max_regenerations = config.options.guard.max_regenerations

  local function try_attempt(attempt)
    if request and not request.active() then
      return
    end
    generate(attempt, function(gen_err, text)
      if request and not request.active() then
        return
      end
      if gen_err then
        callback(gen_err)
        return
      end

      M.check(text, file_context, function(check_err, is_code)
        if request and not request.active() then
          return
        end
        if check_err then
          if config.is_subq() and check_err ~= M.CONTEXT_TOO_SMALL then
            callback(check_err)
          else
            callback(nil, HOLD_BACK, check_err)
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
      end, request)
    end)
  end

  try_attempt(1)
end

return M
