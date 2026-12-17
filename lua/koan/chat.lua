local config = require("koan.config")
local decline = require("koan.decline")
local hints = require("koan.hints")
local history = require("koan.history")
local prompts = require("koan.prompts")
local requests = require("koan.request")
local search = require("koan.search")
local steps = require("koan.steps")

local M = {}

M.current = nil

local function new_id()
  return (vim.uv.random(16):gsub(".", function(byte)
    return string.format("%02x", byte:byte())
  end))
end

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

local function build_messages(thread, mode, question, opts)
  local hist = M.history_messages(thread)
  if question ~= "" and #hist > 0 then
    local last = hist[#hist]
    if last.role == "user" and last.content == question then
      hist[#hist] = nil
    end
  end

  local ctx = prompts.snapshot(thread.bufnr)
  ctx.selection = selection_ctx(thread.selection)
  ctx.history = hist
  ctx.mode = mode
  ctx.level = thread.hints.level
  ctx.question = question
  return prompts.messages(ctx, opts or { stream = true })
end

local function handle_error(thread, err, on_update)
  local request = thread._request
  thread.error = err
  if is_offline(err) then
    thread.status = "offline"
    notify(on_update, thread)
    local delay = (config.options.retry_seconds or 20) * 1000
    request.defer(function()
      if thread.status == "offline" then
        M.retry(thread, on_update)
      end
    end, delay)
  else
    request.finish()
    thread.status = "error"
    notify(on_update, thread)
  end
end

function M.new_thread(bufnr, opts)
  opts = opts or {}
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end

  local file = ""
  local filetype = ""
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    file = vim.api.nvim_buf_get_name(bufnr)
    filetype = vim.bo[bufnr].filetype or ""
  end

  return {
    id = opts.id or new_id(),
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

function M.checked_json(thread, messages, name, schema, callback, ctx)
  if not messages then
    callback(ctx)
    return
  end
  local request = thread._request or requests.begin(thread)
  local provider = require("koan.provider")
  local guard = require("koan.guard")
  local opts = prompts.json_opts(name, schema)

  local function generate(_, on_text)
    if request.active() then
      request.track(provider.complete(messages, opts, on_text))
    end
  end

  guard.run(generate, ctx or prompts.snapshot(thread.bufnr), function(err, text, guard_err)
    if err or guard_err then
      callback(err or guard_err)
      return
    end
    local ok, tbl = pcall(vim.json.decode, text)
    if not ok or type(tbl) ~= "table" then
      callback("bad json")
      return
    end
    callback(nil, tbl)
  end, request)
end

function M.can_send(thread)
  local buf = thread.bufnr
  if buf and not thread.read_only and not thread.restored and vim.api.nvim_buf_is_loaded(buf) then
    thread.file = vim.api.nvim_buf_get_name(buf)
    thread.filetype = vim.bo[buf].filetype
  end
  local valid = not buf or (vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == thread.file)
  if valid and thread.selection_tick and thread.selection_tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    local sel = thread.selection
    local lines = vim.api.nvim_buf_get_lines(buf, sel.start_line - 1, sel.end_line, false)
    valid = vim.deep_equal(lines, sel.lines)
    if valid then
      thread.selection_tick = vim.api.nvim_buf_get_changedtick(buf)
    end
  end
  if thread.read_only or not valid then
    vim.notify("koan: read-only history. Reopen the original file or reselect the lines.", vim.log.levels.WARN)
    return false
  end
  return true
end

function M.start_steps(thread, question, on_update)
  if not M.can_send(thread) then
    return
  end
  question = question or ""
  local mode = #thread.steps.items == 0 and "start" or "more_steps"
  local messages, ctx = build_messages(thread, mode, question, prompts.json_opts("koan_steps", STEPS_SCHEMA))

  local request = requests.begin(thread)
  thread.status = "thinking"
  thread.error = nil
  notify(on_update, thread)

  M.checked_json(thread, messages, "koan_steps", STEPS_SCHEMA, function(err, tbl)
    if not request.active() then
      return
    end
    if err then
      handle_error(thread, err, on_update)
      return
    end

    request.finish()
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
  end, ctx)
end

local function send_internal(thread, question, on_update, skip_user_turn, hidden)
  if not M.can_send(thread) then
    return
  end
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
    requests.cancel(thread)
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
  local messages, ctx = build_messages(thread, req_mode, question)
  local provider = require("koan.provider")
  local guard = require("koan.guard")

  local request = requests.begin(thread)
  if not messages then
    handle_error(thread, ctx, on_update)
    return
  end
  thread.status = "thinking"
  thread.error = nil
  notify(on_update, thread)

  local function generate(_, on_text)
    if not request.active() then
      return
    end
    request.track(provider.stream(messages, {
      on_reasoning = function()
        if not request.active() then
          return
        end
        thread.status = "thinking"
        notify(on_update, thread)
      end,
      on_content = function()
        if not request.active() then
          return
        end
        if thread.status ~= "streaming" then
          thread.status = "streaming"
          notify(on_update, thread)
        end
      end,
      on_done = function(text)
        if not request.active() then
          return
        end
        on_text(nil, text)
      end,
      on_error = function(err)
        if not request.active() then
          return
        end
        on_text(err)
      end,
    }))
  end

  guard.run(generate, ctx, function(err, text)
    if not request.active() then
      return
    end
    if err then
      handle_error(thread, err, on_update)
      return
    end

    local plain = (text or "")
      :gsub("%[([^%]\n]+)%]%(https?://[^%s%)\n]+%)", "%1")
      :gsub("<https?://[^%s>\n]+>", "")
      :gsub("https?://%S+", "")
    plain = vim.trim(plain:gsub("%s+", " "))
    local base = ""
    if thread.steps and thread.steps.items and thread.steps.current then
      local cur = thread.steps.items[thread.steps.current]
      if cur and type(cur.title) == "string" and vim.trim(cur.title) ~= "" then
        base = vim.trim(cur.title)
      end
    end
    if base == "" and plain ~= "" then
      base = plain:sub(1, 80)
    end
    if base == "" and type(thread.last_question) == "string" and vim.trim(thread.last_question) ~= "" then
      base = vim.trim(thread.last_question):sub(1, 80)
    end
    if base == "" and thread.hints then
      base = hints.label(thread.hints.level)
    end
    local ft = vim.trim(thread.filetype or "")
    local topic = base
    if ft ~= "" and topic ~= "" and not topic:lower():find(ft:lower(), 1, true) then
      topic = topic .. " " .. ft
    elseif topic == "" then
      topic = ft
    end

    request.track(search.verify_text(text, {
      topic = topic,
      filetype = ft,
      always_search = req_mode == "example",
    }, function(final_text)
      if not request.active() then
        return
      end
      request.finish()
      thread.error = nil
      thread.status = "idle"
      local turn = {
        role = "assistant",
        content = final_text,
        time = os.time(),
      }
      if req_mode == "stuck" then
        turn.level = req_level
      end
      thread.turns[#thread.turns + 1] = turn
      history.save(thread)
      notify(on_update, thread)
    end))
  end, request)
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
  if not M.can_send(thread) then
    return
  end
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
  if thread.read_only then
    return
  end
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
  if thread.read_only then
    return
  end
  requests.cancel(thread)
  thread.status = "stopped"
  thread.turns[#thread.turns + 1] = {
    role = "assistant",
    kind = "note",
    content = "stopped",
    time = os.time(),
  }
end

return M
