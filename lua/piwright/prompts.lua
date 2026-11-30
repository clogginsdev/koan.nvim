local decline = require("piwright.decline")

local M = {}

local STUCK_LEVELS = {
  [1] = "Hint level 1/3 (question): ask one focused guiding question to help the user see what is happening. Give only this level.",
  [2] = "Hint level 2/3 (concept): explain the underlying concept without naming the exact fix. Give only this level.",
  [3] = "Hint level 3/3 (where to look): point to the specific place in the code to examine without writing any code. Give only this level.",
}

function M.system()
  return table.concat({
    "You are a coding coach helping the user write their own code.",
    "Never write code that belongs in the user's file, not even a single line or a fix.",
    "You may quote official docs (name the source, official docs or MDN first) or show a general example on different data.",
    "Ask guiding questions and keep replies short.",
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
    return "Give the first 3 steps: short title + one guiding question each. Do not write code."
  elseif mode == "more_steps" then
    return "Give the next 3 steps: short title + one guiding question each. Do not write code."
  elseif mode == "example" then
    return "Explain the idea with a short quote from official docs (name the source) and a general example on different data. Do not write code for the user's file."
  end
  return "Answer the user's question as a coding coach without writing code for their file."
end

function M.file_context(ctx)
  local path = ctx.path or ""
  local filetype = ctx.filetype or ""
  local text = ctx.text or ctx.content or ""
  local out = "File: " .. path .. "\n```" .. filetype .. "\n" .. text .. "\n```"
  if ctx.selection then
    local s = ctx.selection.start_line or ctx.selection.start or ctx.selection.s or 1
    local e = ctx.selection.end_line or ctx.selection.finish or ctx.selection.stop or ctx.selection.e or s
    local sel_text = ctx.selection.text or ""
    out = out .. string.format("\nSelected lines %d-%d:\n```\n%s\n```", s, e, sel_text)
  end
  return out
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
  local question = ctx.question
  local last_content = instruction
  if question and vim.trim(question) ~= "" then
    last_content = instruction .. "\n\n" .. question
  end

  list[#list + 1] = { role = "user", content = last_content }
  return list
end

return M
