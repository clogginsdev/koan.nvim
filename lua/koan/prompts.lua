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
    return ellipsis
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

local function total_tokens(list)
  local total = 0
  for _, msg in ipairs(list) do
    total = total + config.estimate_tokens(msg.content)
  end
  return total
end

-- Keep the prompt within max_context_tokens: trim the file context first,
-- then drop the oldest history turns, then shorten the current question.
local function fit_context(list, file_index, history_range, last_index)
  local limit = config.max_context_tokens()
  if total_tokens(list) <= limit then
    return
  end

  local file_msg = list[file_index]
  local others = total_tokens(list) - config.estimate_tokens(file_msg.content)
  local budget = math.max(0, limit - others)
  file_msg.content = trim_end(file_msg.content, budget * 4)

  while total_tokens(list) > limit do
    local from, to = history_range[1], history_range[2]
    if from > to then
      break
    end
    table.remove(list, from)
    history_range[2] = to - 1
    last_index = last_index - 1
  end

  if total_tokens(list) > limit then
    local last = list[last_index]
    local rest = total_tokens(list) - config.estimate_tokens(last.content)
    local budget = math.max(0, limit - rest)
    last.content = trim_end(last.content, budget * 4)
  end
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

function M.messages(ctx)
  local list = {
    { role = "system", content = M.system() },
    { role = "user", content = M.file_context(ctx) },
  }

  local history_from = #list + 1
  if ctx.history then
    for _, entry in ipairs(ctx.history) do
      list[#list + 1] = { role = entry.role, content = entry.content }
    end
  end
  local history_to = #list

  local instruction = M.mode_instruction(ctx.mode, ctx.level)
  local last_content = instruction
  if ctx.selection then
    local sel = ctx.selection
    last_content = last_content
      .. string.format("\nThe question is about the selected lines %d-%d only.", sel.start_line, sel.end_line)
  end
  local question = ctx.question
  if question and vim.trim(question) ~= "" then
    last_content = last_content .. "\n\n" .. question
  end

  list[#list + 1] = { role = "user", content = last_content }
  fit_context(list, 2, { history_from, history_to }, #list)
  return list
end

return M
