local config = require("koan.config")
local decline = require("koan.decline")

local M = {}

local STUCK_LEVELS = {
  [1] = "Hint level 1/3 (question): ask one focused guiding question to help the user see what is happening. Give only this level.",
  [2] = "Hint level 2/3 (concept): explain the underlying concept without naming the exact fix. Give only this level.",
  [3] = "Hint level 3/3 (where to look): point to the specific place in the code to examine without writing the fix or solution code for their file. Give only this level.",
}

local function trim_end(text, max_bytes)
  if max_bytes <= 0 then
    return ""
  end
  local ellipsis = "…"
  if max_bytes <= #ellipsis then
    return max_bytes == #ellipsis and ellipsis or ""
  end
  local keep = max_bytes - #ellipsis
  while keep > 0 do
    local next_byte = text:byte(keep + 1)
    if not next_byte or next_byte < 128 or next_byte >= 192 then
      break
    end
    keep = keep - 1
  end
  return text:sub(1, keep) .. ellipsis
end

function M.snapshot(bufnr)
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  local ctx = { bufnr = bufnr, path = "", filetype = "", lines = {}, text = "" }
  if bufnr and vim.api.nvim_buf_is_loaded(bufnr) then
    ctx.tick = vim.api.nvim_buf_get_changedtick(bufnr)
    ctx.path = vim.api.nvim_buf_get_name(bufnr)
    ctx.filetype = vim.bo[bufnr].filetype
    ctx.lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    ctx.text = table.concat(ctx.lines, "\n")
  end
  return ctx
end

function M.json_opts(name, schema)
  return {
    response_format = {
      type = "json_schema",
      json_schema = { name = name, strict = true, schema = schema },
    },
  }
end

local function encoded_size(text)
  return #vim.json.encode(text) - 2
end

-- Budget escaped bytes for wire payloads, not just the unescaped source.
local function fit(text, bytes, size)
  if #text <= bytes and size(text) <= bytes then
    return text
  end
  local clipped = trim_end(text, math.min(#text, bytes))
  local cost = size(clipped)
  while #clipped > 0 and cost > bytes do
    clipped = trim_end(clipped, math.floor(#clipped * bytes / cost))
    cost = size(clipped)
  end
  return clipped
end

function M.system()
  return table.concat({
    "You are a coding coach helping the user write their own code.",
    "Never write the exact code, fix, or patch that belongs in the user's file, not even a single line.",
    "You may quote official docs (name the source, official docs or MDN first) or show short example code that illustrates the idea using different names, values, or data from the user's file.",
    "Ask guiding questions and keep replies short.",
    'When asked to write the code for their file, reply exactly with "'
      .. decline.TEXT
      .. '" and offer the next hint.',
  }, "\n")
end

function M.mode_instruction(mode, level)
  if mode == "stuck" then
    local n = math.max(1, math.min(3, level or 1))
    return STUCK_LEVELS[n]
  elseif mode == "start" then
    return "Give the first 3 steps: short title + one guiding question each. Do not write code for the user's file."
  elseif mode == "more_steps" then
    return "Give the next 3 steps: short title + one guiding question each. Do not write code for the user's file."
  elseif mode == "example" then
    return "Explain the idea with a short quote from official docs (name the source) and short example code using different names or data from the user's file. Do not write code that belongs in the user's file."
  end
  return "Answer the user's question as a coding coach. Use short illustrative examples when helpful, but do not write the exact code or fix for the user's file."
end

function M.file_context(ctx)
  local ft = ctx.filetype or ""
  if ctx.selection then
    local sel = ctx.selection
    local header = "File: " .. (ctx.path or "")
    if ft ~= "" then
      header = header .. " (" .. ft .. ")"
    end
    return string.format(
      "%s\nThe user is asking about ONLY these selected lines %d-%d:\n```%s\n%s\n```\nThe rest of the file is background, not the question's focus:\n```%s\n%s\n```",
      header,
      sel.start_line,
      sel.end_line,
      ft,
      sel.text or "",
      ft,
      ctx.text or ""
    )
  end
  return "File: " .. (ctx.path or "") .. "\n```" .. ft .. "\n" .. (ctx.text or "") .. "\n```"
end

-- Put the requested lines before background when the whole file won't fit.
local function excerpt(ctx, bytes, size)
  local rows, used, seen = {}, 0, {}
  local separator = size("\n")
  local function add(n)
    if not ctx.lines[n] or seen[n] then
      return true
    end
    local row = string.format("L%d: %s", n, ctx.lines[n])
    local cost = size(row) + (#rows > 0 and separator or 0)
    if used + cost > bytes then
      return false
    end
    rows[#rows + 1] = row
    used = used + cost
    seen[n] = true
    return true
  end
  for i, n in ipairs(ctx.changed or {}) do
    if not add(n) then
      return table.concat(rows, "\n"), i - 1
    end
  end
  if ctx.changed_only then
    return table.concat(rows, "\n")
  end
  local first = ctx.changed and ctx.changed[1] or ctx.selection.start_line
  local last = ctx.selection and ctx.selection.end_line or first
  for distance = 1, #ctx.lines do
    if not add(first - distance) or not add(last + distance) then
      break
    end
  end
  return table.concat(rows, "\n")
end

function M.bounded_file(ctx, bytes, wire)
  local size = wire and encoded_size or string.len
  if type(ctx) == "string" then
    return fit(ctx, bytes, size)
  end
  local source = ctx.text or ""
  local included
  if ctx.lines and (ctx.changed or ctx.selection) then
    local overhead = size(M.file_context(vim.tbl_extend("force", ctx, { text = "" })))
    if ctx.changed_only or #source + overhead > bytes or size(source) + overhead > bytes then
      if overhead > bytes then
        return ""
      end
      source, included = excerpt(ctx, bytes - overhead, size)
      if included == 0 then
        return ""
      end
    end
  end
  local file = M.file_context(vim.tbl_extend("force", ctx, { text = source }))
  return fit(file, bytes, size), included
end

function M.has_focus(ctx, file)
  if type(ctx) == "string" then
    return ctx == "" or file ~= ""
  end
  if file == "" then
    return false
  end
  if ctx.selection then
    return file:find(ctx.selection.text, 1, true) ~= nil
  end
  if ctx.changed then
    local line = ctx.lines[ctx.changed[1]]
    return line and file:find(line, 1, true) ~= nil
  end
  local body = file:match("\n```[^\n]*\n(.*)")
  return ctx.text == "" or (body ~= nil and body ~= "" and body ~= "…")
end

function M.messages(ctx, opts)
  local instruction = M.mode_instruction(ctx.mode, ctx.level)
  if ctx.selection then
    local sel = ctx.selection
    instruction = instruction
      .. string.format("\nThe question is about the selected lines %d-%d only.", sel.start_line, sel.end_line)
  end
  local history = ctx.history or {}
  local last_turn = #history
  local question = ctx.question or ""
  if vim.trim(question) == "" and last_turn > 0 and history[last_turn].role == "user" then
    -- A stopped request leaves its question unanswered. Budget it as the current question.
    question = history[last_turn].content
    last_turn = last_turn - 1
  end
  if vim.trim(question) ~= "" then
    instruction = instruction .. "\n\n" .. question
  end

  local first = { role = "system", content = M.system() }
  local file = { role = "user", content = "" }
  local last = { role = "user", content = instruction }
  local limit = config.max_context_tokens()
  local function cost(entry)
    return opts and (#vim.json.encode(entry) + 1) or config.estimate_tokens(entry.content) * 4
  end
  local bytes = 4 * limit - cost(first) - cost(last)
  if opts then
    local provider = require("koan.provider")
    bytes = 4 * limit - #vim.json.encode(provider.chat_body({ first, file, last }, opts))
  end
  if bytes < 0 then
    return nil, "Context limit too small for the instructions and question."
  end

  local start = last_turn + 1
  local allowance = math.floor(bytes / 2)
  if ctx.selection or ctx.changed then
    local focused = M.file_context(vim.tbl_extend("force", ctx, { text = "" }))
    allowance = ctx.changed and 0 or math.min(allowance, bytes - encoded_size(focused))
  end
  -- A question can have several answers when the user requests more hints.
  while start > 1 do
    local pos, group = start, 0
    while pos > 1 and history[pos - 1].role == "assistant" do
      pos = pos - 1
      group = group + cost(history[pos])
    end
    if pos > 1 and history[pos - 1].role == "user" then
      pos = pos - 1
      group = group + cost(history[pos])
    end
    if pos == start or group > allowance then
      break
    end
    allowance, bytes, start = allowance - group, bytes - group, pos
  end
  local included
  file.content, included = M.bounded_file(ctx, math.min(bytes, ctx.file_budget or bytes), opts ~= nil)
  if opts and (file.content == "" or not M.has_focus(ctx, file.content)) then
    return nil, "Context limit too small. Select fewer lines or shorten the question."
  end
  if included then
    ctx.changed = vim.list_slice(ctx.changed, 1, included)
  end
  local list = { first, file }
  for i = start, last_turn do
    list[#list + 1] = history[i]
  end
  list[#list + 1] = last
  return list, ctx
end

return M
