local config = require("piwright.config")
local decline = require("piwright.decline")
local hints = require("piwright.hints")
local history = require("piwright.history")
local prompts = require("piwright.prompts")
local steps = require("piwright.steps")

local M = {}

M.current = nil

local next_id = 0

local STEPS_SCHEMA = {
  type = "object",
  properties = {
    intro = { type = "string" },
    steps = {
      type = "array",
      items = {
        type = "object",
        properties = {
          title = { type = "string" },
          question = { type = "string" },
        },
        required = { "title", "question" },
        additionalProperties = false,
      },
    },
  },
  required = { "intro", "steps" },
  additionalProperties = false,
}

local function notify(on_update, thread)
  if on_update then
    on_update(thread)
  end
end

local function buffer_text(bufnr)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
  end
  return ""
end

local function is_offline(err)
  return err == "offline" or (type(err) == "string" and err:find("Can't reach", 1, true) ~= nil)
end

local function selection_ctx(selection)
  if not selection then
    return nil
  end
  return {
    start_line = selection.start_line,
    end_line = selection.end_line,
    text = table.concat(selection.lines or {}, "\n"),
  }
end

local function build_messages(thread, mode, question)
  local hist = M.history_messages(thread)
  if question ~= "" and #hist > 0 then
    local last = hist[#hist]
    if last.role == "user" and last.content == question then
      hist[#hist] = nil
    end
  end

  return prompts.messages({
    path = thread.file,
    filetype = thread.filetype,
    text = buffer_text(thread.bufnr),
    selection = selection_ctx(thread.selection),
    history = hist,
    mode = mode,
    level = thread.hints.level,
    question = question,
  })
end

local function handle_error(thread, err, on_update)
  thread.handle = nil
  thread.error = err
  if is_offline(err) then
    thread.status = "offline"
    notify(on_update, thread)
    local delay = (config.options.retry_seconds or 20) * 1000
    vim.defer_fn(function()
      if thread.status == "offline" then
        M.retry(thread, on_update)
      end
    end, delay)
  else
    thread.status = "error"
    notify(on_update, thread)
  end
end

function M.new_thread(bufnr, opts)
  opts = opts or {}
  next_id = next_id + 1

  local file = ""
  local filetype = ""
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    file = vim.api.nvim_buf_get_name(bufnr)
    filetype = vim.bo[bufnr].filetype or ""
  end

  return {
    id = next_id,
    bufnr = bufnr,
    file = file,
    filetype = filetype,
    selection = opts.selection,
    scope_line = opts.scope_line,
    source = opts.source or "sidebar",
    mode = opts.mode or "ask",
    hints = hints.new(),
    steps = steps.new(),
    turns = {},
    status = "idle",
    error = nil,
    last_question = nil,
    created = os.time(),
    handle = nil,
    _req_id = 0,
  }
end

function M.file_context(thread)
  return "File: " .. (thread.file or "") .. "\n" .. buffer_text(thread.bufnr)
end

function M.history_messages(thread)
  local list = {}
  for _, turn in ipairs(thread.turns or {}) do
    if turn.kind ~= "error" and turn.kind ~= "note" and turn.kind ~= "coach_scope" then
      list[#list + 1] = { role = turn.role, content = turn.content }
    end
  end
  return list
end

function M.checked_json(thread, messages, name, schema, callback)
  local subq = require("piwright.subq")
  local guard = require("piwright.guard")
  local opts = {
    response_format = {
      type = "json_schema",
      json_schema = {
        name = name,
        strict = true,
        schema = schema,
      },
    },
  }

  local function generate(_, on_text)
    subq.complete(messages, opts, on_text)
  end

  guard.run(generate, M.file_context(thread), function(err, text)
    if err then
      callback(err)
      return
    end
    local ok, tbl = pcall(vim.json.decode, text)
    if not ok or type(tbl) ~= "table" then
      callback("bad json")
      return
    end
    callback(nil, tbl)
  end)
end

function M.start_steps(thread, question, on_update)
  question = question or ""
  local mode = #thread.steps.items == 0 and "start" or "more_steps"
  local messages = build_messages(thread, mode, question)

  thread._req_id = (thread._req_id or 0) + 1
  local req_id = thread._req_id
  thread.status = "thinking"
  thread.error = nil
  notify(on_update, thread)

  M.checked_json(thread, messages, "piwright_steps", STEPS_SCHEMA, function(err, tbl)
    if req_id ~= thread._req_id then
      return
    end
    if err then
      handle_error(thread, err, on_update)
      return
    end

    steps.add(thread.steps, tbl.steps or {})
    thread.turns[#thread.turns + 1] = {
      role = "assistant",
      kind = "steps",
      content = tbl.intro or "",
      time = os.time(),
    }
    thread.status = "idle"
    thread.error = nil
    history.save(thread)
    notify(on_update, thread)
  end)
end

local function send_internal(thread, question, on_update, skip_user_turn, hidden)
  question = question or ""
  if not skip_user_turn and question ~= "" then
    thread.turns[#thread.turns + 1] = {
      role = "user",
      content = question,
      hidden = hidden or nil,
      time = os.time(),
    }
    thread.last_question = question
  end

  if decline.is_code_request(question) then
    thread.turns[#thread.turns + 1] = {
      role = "assistant",
      content = table.concat(decline.lines(thread.hints.level), "\n"),
      kind = "decline",
      time = os.time(),
    }
    thread.status = "idle"
    thread.error = nil
    history.save(thread)
    notify(on_update, thread)
    return
  end

  if thread.mode == "start" then
    M.start_steps(thread, question, on_update)
    return
  end

  local req_mode = thread.mode
  local req_level = thread.hints.level
  local messages = build_messages(thread, req_mode, question)
  local subq = require("piwright.subq")
  local guard = require("piwright.guard")

  thread._req_id = (thread._req_id or 0) + 1
  local req_id = thread._req_id
  thread.status = "thinking"
  thread.error = nil
  notify(on_update, thread)

  local function generate(_, on_text)
    thread.handle = subq.stream(messages, {
      on_reasoning = function()
        if req_id ~= thread._req_id then
          return
        end
        thread.status = "thinking"
        notify(on_update, thread)
      end,
      on_content = function()
        if req_id ~= thread._req_id then
          return
        end
        if thread.status ~= "streaming" then
          thread.status = "streaming"
          notify(on_update, thread)
        end
      end,
      on_done = function(text)
        if req_id ~= thread._req_id then
          return
        end
        on_text(nil, text)
      end,
      on_error = function(err)
        if req_id ~= thread._req_id then
          return
        end
        on_text(err)
      end,
    })
  end

  guard.run(generate, M.file_context(thread), function(err, text)
    if req_id ~= thread._req_id then
      return
    end
    if err then
      handle_error(thread, err, on_update)
      return
    end

    thread.handle = nil
    thread.error = nil
    thread.status = "idle"
    local turn = {
      role = "assistant",
      content = text,
      time = os.time(),
    }
    if req_mode == "stuck" then
      turn.level = req_level
    end
    thread.turns[#thread.turns + 1] = turn
    history.save(thread)
    notify(on_update, thread)
  end)
end

function M.send(thread, question, on_update, opts)
  send_internal(thread, question, on_update, false, opts and opts.hidden)
end

function M.retry(thread, on_update)
  if thread.retry then
    thread.retry()
    return
  end
  send_internal(thread, thread.last_question or "", on_update, true)
end

function M.next(thread, on_update)
  if thread.mode == "start" then
    if steps.next(thread.steps) == "need_more" then
      M.start_steps(thread, "", on_update)
    else
      notify(on_update, thread)
    end
    return
  end

  hints.next(thread.hints)
  thread.mode = "stuck"
  M.send(thread, "", on_update)
end

function M.back(thread, on_update)
  if thread.mode == "start" then
    steps.back(thread.steps)
  else
    hints.back(thread.hints)
  end
  notify(on_update, thread)
end

function M.example(thread, on_update)
  local prev = thread.mode
  thread.mode = "example"
  M.send(thread, "", on_update)
  thread.mode = prev
end

function M.stop(thread)
  thread._req_id = (thread._req_id or 0) + 1
  if thread.handle and thread.handle.stop then
    thread.handle.stop()
  end
  thread.handle = nil
  thread.status = "stopped"
  thread.turns[#thread.turns + 1] = {
    role = "assistant",
    kind = "note",
    content = "stopped",
    time = os.time(),
  }
end

return M
