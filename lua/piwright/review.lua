local chat = require("piwright.chat")
local config = require("piwright.config")
local history = require("piwright.history")
local prompts = require("piwright.prompts")
local quickfix = require("piwright.quickfix")
local sidebar = require("piwright.sidebar")

local M = {}

M.NS = vim.api.nvim_create_namespace("piwright_review")

local REVIEW_QUESTION =
  "Review this file. For each issue give the 1-based line number, a short title, and an explanation written as guiding questions or the concept involved. Never write or rewrite code, never show the fix. Also name one thing that is good. At most 5 notes."

M.SCHEMA = {
  type = "object",
  properties = {
    intro = { type = "string" },
    notes = {
      type = "array",
      items = {
        type = "object",
        properties = {
          line = { type = "integer" },
          title = { type = "string" },
          explanation = { type = "string" },
        },
        required = { "line", "title", "explanation" },
        additionalProperties = false,
      },
    },
    good = { type = "string" },
  },
  required = { "intro", "notes", "good" },
  additionalProperties = false,
}

local function is_offline(err)
  return err == "offline" or (type(err) == "string" and err:find("Can't reach", 1, true) ~= nil)
end

function M.messages(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = ""
  local filetype = ""
  local text = ""
  if vim.api.nvim_buf_is_valid(bufnr) then
    path = vim.api.nvim_buf_get_name(bufnr)
    filetype = vim.bo[bufnr].filetype or ""
    text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
  end

  return prompts.messages({
    path = path,
    filetype = filetype,
    text = text,
    history = {},
    mode = "ask",
    question = REVIEW_QUESTION,
  })
end

function M.lines(result)
  local out = {}
  out[#out + 1] = result.intro or ""
  out[#out + 1] = ""

  for _, note in ipairs(result.notes or {}) do
    out[#out + 1] = string.format("L%d  %s  <CR> jump", note.line, note.title or "")
    out[#out + 1] = note.explanation or ""
    out[#out + 1] = ""
  end

  out[#out + 1] = "Good"
  out[#out + 1] = result.good or ""
  out[#out + 1] = ""
  out[#out + 1] = "]q / [q  next / prev   r re-review"
  return out
end

local function set_signs(bufnr, notes)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, M.NS, 0, -1)
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, note in ipairs(notes or {}) do
    local lnum = tonumber(note.line)
    if lnum and lnum >= 1 and lnum <= line_count then
      vim.api.nvim_buf_set_extmark(bufnr, M.NS, lnum - 1, 0, {
        sign_text = "●",
        sign_hl_group = "PiwrightWarnText",
      })
    end
  end
end

function M.run(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, M.NS, 0, -1)
  end
  local thread = chat.new_thread(bufnr, { source = "sidebar", mode = "ask" })
  thread.retry = function()
    M.run(bufnr)
  end
  thread.last_question = "Review"
  thread._req_id = (thread._req_id or 0) + 1
  local req_id = thread._req_id
  thread.status = "thinking"
  thread.error = nil

  sidebar.open()
  sidebar.render(thread)

  chat.checked_json(thread, M.messages(bufnr), "review", M.SCHEMA, function(err, result)
    if req_id ~= thread._req_id then
      return
    end

    if err then
      thread.error = err
      if is_offline(err) then
        thread.status = "offline"
        sidebar.render(thread)
        local delay = (config.options.retry_seconds or 20) * 1000
        vim.defer_fn(function()
          if thread.status == "offline" then
            thread.retry()
          end
        end, delay)
      else
        thread.status = "error"
        sidebar.render(thread)
      end
      return
    end

    local notes = result.notes or {}
    thread.turns[#thread.turns + 1] = {
      role = "assistant",
      kind = "review",
      content = table.concat(M.lines(result), "\n"),
      review = result,
      time = os.time(),
    }
    thread.review_count = #notes
    thread.status = "idle"
    thread.error = nil

    set_signs(bufnr, notes)
    quickfix.set("Piwright review", quickfix.items(bufnr, notes))
    history.save(thread)
    sidebar.render(thread)
  end)

  return thread
end

return M
