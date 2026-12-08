local config = require("koan.config")
local decline = require("koan.decline")

local M = {}

local STUCK_LEVELS = {
  [1] = "Hint level 1/3 (question): ask one guiding question tied to a specific line of the user's code, with one tiny thing to try or predict. Keep it short. Give only this level.",
  [2] = "Hint level 2/3 (concept): explain the concept in at most 3 plain sentences using the user's own values. No lecture and no fix. Give only this level.",
  [3] = "Hint level 3/3 (where to look): name the exact line or spot to examine and what to trace there. Keep it short; no code and no fix. Give only this level.",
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

local function trim_file_context(list)
  local limit = config.max_context_tokens()
  local total = 0
  for _, msg in ipairs(list) do
    total = total + config.estimate_tokens(msg.content)
  end
  if total <= limit then
    return
  end

  local file_msg = list[2]
  local other_tokens = total - config.estimate_tokens(file_msg.content)
  local budget_tokens = math.max(0, limit - other_tokens)
  file_msg.content = trim_end(file_msg.content, budget_tokens * 4)
end

function M.system()
  return table.concat({
    "You are a warm, direct human coding coach helping the user write their own code, not a textbook.",
    "Never write code that belongs in the user's file, not even a single line or a fix.",
    "No rewritten lines, pasteable snippets for their file, or pseudocode that maps onto their solution.",
    "You may quote official docs (name the source, official docs or MDN first) or show a general example on different data.",
    "Keep normal replies to 2 to 4 sentences. No headings, bullet lists, or bold in coaching prose.",
    "Answer their question directly. Use backticks for their variable names and existing line fragments; reuse their own example, except when showing a general example on different data.",
    "Define an unfamiliar term in one plain sentence using their own string or line.",
    "Notice what they already got right and explain why it works when relevant; use a nearby working line as a comparison.",
    "End normal replies with ONE concrete thing to try or predict now, with a small payoff or curiosity: run it, change a value, predict the output, or compare two lines. Guide, don't pile up questions.",
    "Be encouraging without fluff: no 'Great question!', cheerleading, apologies, or 'As a coach'.",
    'When asked to write the code, reply exactly with "'
      .. decline.TEXT
      .. '" and offer the next hint.',
  }, "\n")
end

function M.mode_instruction(mode, level)
  if mode == "stuck" then
    local n = math.max(1, math.min(3, level or 1))
    return STUCK_LEVELS[n]
  elseif mode == "start" then
    return "Give the first 2 steps, never overlapping each other or earlier steps. Each step must have a 2 to 4 word title and a nonempty question referring to the user's actual code and asking them to try or predict one small thing."
      .. " In the intro field, use 1 or 2 sentences naming their specific line and what they want to figure out, plus a one-line, encouragement-free nudge toward the first step."
      .. " If their message is a question or a vocabulary gap, answer it first in those sentences, in the coach voice using their own example."
      .. " Do not announce 'Here are the next N steps' or any step count. Do not write code."
  elseif mode == "more_steps" then
    return "Give the next 2 steps, never overlapping each other or earlier steps. Each step must have a 2 to 4 word title and a nonempty question referring to the user's actual code and asking them to try or predict one small thing."
      .. " In the intro field, use 1 or 2 sentences naming their specific line and what they want to figure out, plus a one-line, encouragement-free nudge toward the first step."
      .. " Do not announce 'Here are the next N steps' or any step count. Do not write code."
  elseif mode == "example" then
    return "Explain the idea with a short quote from official docs (name the source, official docs or MDN first) and a general example on different data. In the same warm, direct coach voice, briefly connect it to the user's actual variable or line, then end with one small thing to try or predict. Do not write code for the user's file."
  end
  return "Answer the user's question in the warm, direct coach voice in 2 to 4 sentences, anchored to their actual variables and values. End with one small thing to try or predict. Do not write code for their file."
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

  if ctx.history then
    for _, entry in ipairs(ctx.history) do
      list[#list + 1] = { role = entry.role, content = entry.content }
    end
  end

  local instruction = M.mode_instruction(ctx.mode, ctx.level)
  local last_content = instruction
  if ctx.selection then
    local sel = ctx.selection
    last_content = last_content
      .. string.format("\nThe question is about the selected lines %d-%d only.", sel.start_line, sel.end_line)
  end
  if (ctx.mode == "start" or ctx.mode == "more_steps") and ctx.steps and #ctx.steps > 0 then
    last_content = last_content .. "\n\nSteps already given (do not repeat or rephrase them):"
    for _, step in ipairs(ctx.steps) do
      last_content = last_content .. "\n- " .. step.title .. ": " .. step.question
    end
  end
  local question = ctx.question
  if question and vim.trim(question) ~= "" then
    last_content = last_content .. "\n\n" .. question
  end

  list[#list + 1] = { role = "user", content = last_content }
  trim_file_context(list)
  return list
end

return M
