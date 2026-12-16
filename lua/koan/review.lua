local chat = require("koan.chat")
local config = require("koan.config")
local history = require("koan.history")
local prompts = require("koan.prompts")
local quickfix = require("koan.quickfix")
local requests = require("koan.request")
local sidebar = require("koan.sidebar")

local M = {}

M.NS = vim.api.nvim_create_namespace("koan_review")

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
  local ctx = prompts.snapshot(bufnr)
  ctx.question = REVIEW_QUESTION
  return prompts.messages(ctx, prompts.json_opts("review", M.SCHEMA))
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
        sign_hl_group = "KoanWarnText",
      })
    end
  end
end

function M.run(bufnr)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, M.NS, 0, -1)
  local thread = chat.new_thread(bufnr, { source = "sidebar", mode = "ask" })
  thread.retry = function()
    requests.cancel(thread)
    M.run(bufnr)
  end
  thread.last_question = "Review"
  local request = requests.begin(thread)
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  thread.status = "thinking"
  thread.error = nil

  sidebar.open()
  sidebar.render(thread)

  local messages, ctx = M.messages(bufnr)
  chat.checked_json(thread, messages, "review", M.SCHEMA, function(err, result)
    if not request.active() then
      return
    end
    if not vim.api.nvim_buf_is_loaded(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick
      or vim.api.nvim_buf_get_name(bufnr) ~= thread.file then
      err = "File changed. Run review again."
    end

    if err then
      thread.error = err
      if is_offline(err) then
        thread.status = "offline"
        sidebar.refresh(thread)
        local delay = (config.options.retry_seconds or 20) * 1000
        request.defer(function()
          if thread.status == "offline" and chat.current == thread and sidebar.is_open()
            and vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_changedtick(bufnr) == tick then
            thread.retry()
          end
        end, delay)
      else
        thread.status = "error"
        request.finish()
        sidebar.refresh(thread)
      end
      return
    end

    request.finish()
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

    if chat.current == thread then
      set_signs(bufnr, notes)
      quickfix.set("Koan review", quickfix.items(bufnr, notes))
    end
    history.save(thread)
    sidebar.refresh(thread)
  end, ctx)

  return thread
end

return M
