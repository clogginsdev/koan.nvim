local config = require("koan.config")
local sse = require("koan.sse")

local M = {}

local RAW_TAIL_BYTES = 8192

local MODEL_QUIRKS = {
  { prefix = "subq-savant", no_temperature = true, reasoning_effort = true },
  { prefix = "gpt-5.6-luna", max_completion_tokens = true },
  { prefix = "gpt-6-luna", max_completion_tokens = true },
}

local ALLOWED_EFFORT = { low = true, high = true, max = true }

local function model_quirks(model)
  if type(model) ~= "string" then
    return nil
  end
  for _, q in ipairs(MODEL_QUIRKS) do
    if vim.startswith(model, q.prefix) then
      return q
    end
  end
  return nil
end

local function parse_http_response(stdout)
  stdout = stdout or ""
  local body, code_str = stdout:match("^(.*)\n(%d%d%d)$")
  if not code_str then
    -- Without the -w marker there is no status: never read the body as one.
    local code = vim.trim(stdout):match("(%d%d%d)$")
    local num = code and tonumber(code) or nil
    return stdout, (num and num >= 100) and num or nil
  end
  return body, tonumber(code_str)
end

local function extract_message(decoded)
  if type(decoded) ~= "table" then
    return nil
  end
  if type(decoded.error) == "table" and decoded.error.message and decoded.error.message ~= vim.NIL then
    return tostring(decoded.error.message)
  end
  if type(decoded.error) == "string" and decoded.error ~= "" then
    return decoded.error
  end
  if type(decoded.detail) == "table" and decoded.detail.message and decoded.detail.message ~= vim.NIL then
    return tostring(decoded.detail.message)
  end
  if type(decoded.detail) == "string" and decoded.detail ~= "" then
    return decoded.detail
  end
  if type(decoded.message) == "string" and decoded.message ~= "" then
    return decoded.message
  end
  return nil
end

function M.extract_error(decoded, status)
  local msg = extract_message(decoded)
  if status and msg then
    return "HTTP " .. tostring(status) .. ": " .. msg
  end
  if status then
    return "HTTP " .. tostring(status)
  end
  if msg then
    return msg
  end
  return "HTTP error"
end

local function extract_content(decoded)
  if type(decoded) == "table" and type(decoded.choices) == "table" and type(decoded.choices[1]) == "table" then
    local msg = decoded.choices[1].message
    if type(msg) == "table" and msg.content ~= nil and msg.content ~= vim.NIL then
      return msg.content
    end
  end
  return nil
end

local function write_body_file(body)
  local path = vim.fn.tempname()
  vim.fn.writefile({ vim.json.encode(body) }, path, "b")
  return path
end

local function remove_file(path)
  if path then
    pcall(os.remove, path)
  end
end

local function read_http_status(path)
  if not path then
    return nil
  end
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local status = nil
  for line in f:lines() do
    local code = line:match("^HTTP/%S+%s+(%d%d%d)")
    if code then
      status = tonumber(code)
    end
  end
  f:close()
  return status
end

function M.chat_body(messages, opts)
  opts = opts or {}
  local p = config.options.provider
  local model = p.model
  local limit = opts.max_tokens or p.max_tokens
  local body = {
    model = model,
    messages = messages,
    stream = opts.stream == true,
  }
  local quirks = model_quirks(model)
  if quirks and quirks.max_completion_tokens then
    body.max_completion_tokens = limit
  else
    body.max_tokens = limit
  end
  if quirks then
    if quirks.no_temperature then
      body.temperature = nil
    end
    if quirks.reasoning_effort then
      local effort = config.options.reasoning_effort
      if ALLOWED_EFFORT[effort] then
        body.reasoning_effort = effort
      end
    end
  end
  if opts.response_format ~= nil then
    body.response_format = opts.response_format
  end
  return body
end

function M.decide_body(state, question_name, instructions, criteria)
  return {
    model = config.options.guard_model,
    state = state,
    questions = {
      [question_name] = {
        type = "noul",
        instructions = instructions,
        criteria = criteria,
      },
    },
  }
end

function M.api_key()
  local env_name = config.options.provider and config.options.provider.api_key_env
  if type(env_name) ~= "string" or env_name == "" then
    return nil
  end
  local key = os.getenv(env_name)
  if not key or key == "" then
    return nil
  end
  return key
end

function M.auth_config(key)
  local token = key
  if token == nil then
    token = M.api_key()
  end
  if not token or token == "" then
    return nil
  end
  -- curl config values are quoted: escape so a key with quotes or newlines
  -- cannot break out of the header value.
  local safe = token:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n]", "")
  return 'header = "Authorization: Bearer ' .. safe .. '"\n'
end

function M.curl_args(method, path, body_path, stream, has_auth, header_path)
  local p = config.options.provider
  local timeout = tostring(config.options.timeout_seconds)
  local base_url = (p.base_url or ""):gsub("/+$", "")
  local args = { "curl", "-sS" }
  if stream then
    args[#args + 1] = "-N"
  end
  args[#args + 1] = "--connect-timeout"
  args[#args + 1] = timeout
  if stream then
    vim.list_extend(args, { "--speed-limit", "1", "--speed-time", timeout })
  else
    args[#args + 1] = "--max-time"
    args[#args + 1] = timeout
  end
  args[#args + 1] = "-X"
  args[#args + 1] = method
  args[#args + 1] = base_url .. path
  args[#args + 1] = "-H"
  args[#args + 1] = "Content-Type: application/json"
  if not stream then
    args[#args + 1] = "-w"
    args[#args + 1] = "\n%{http_code}"
  elseif header_path then
    args[#args + 1] = "-D"
    args[#args + 1] = header_path
  end
  if has_auth == nil then
    has_auth = M.api_key() ~= nil
  end
  if has_auth then
    args[#args + 1] = "-K"
    args[#args + 1] = "-"
  end
  if body_path then
    args[#args + 1] = "--data-binary"
    args[#args + 1] = "@" .. body_path
  end
  return args
end

local function request(method, path, body, callback)
  local auth = M.auth_config()
  local body_path = body and write_body_file(body) or nil
  local args = M.curl_args(method, path, body_path, false, auth ~= nil)
  local sys_opts = { text = true }
  if auth then
    sys_opts.stdin = auth
  end

  local job = vim.system(args, sys_opts, function(res)
    remove_file(body_path)
    vim.schedule(function()
      if res.code ~= 0 then
        callback("offline")
        return
      end

      local raw, status = parse_http_response(res.stdout)
      local ok, decoded = pcall(vim.json.decode, raw)
      if not status or status < 200 or status >= 300 then
        callback(M.extract_error(ok and decoded or nil, status))
        return
      end

      if not ok or type(decoded) ~= "table" then
        callback("bad json")
        return
      end

      callback(nil, decoded)
    end)
  end)
  return { stop = function()
    if job and (not job.is_closing or not job:is_closing()) then
      pcall(job.kill, job, 15)
    end
  end }
end

function M.models(callback)
  request("GET", "/models", nil, function(err, decoded)
    if err then
      callback(err)
      return
    end
    if type(decoded.data) ~= "table" then
      callback("bad models response")
      return
    end
    local ids = {}
    for _, item in ipairs(decoded.data) do
      if type(item) == "table" and type(item.id) == "string" then
        ids[#ids + 1] = item.id
      end
    end
    callback(nil, ids)
  end)
end

function M.request_json(path, body, callback)
  return request("POST", path, body, callback)
end

function M.complete(messages, opts, callback)
  local chat_opts = vim.tbl_extend("force", opts or {}, { stream = false })
  return M.request_json("/chat/completions", M.chat_body(messages, chat_opts), function(err, decoded)
    if err then
      callback(err)
      return
    end
    local content = extract_content(decoded)
    if content == nil then
      callback("empty reply")
      return
    end
    callback(nil, content)
  end)
end

function M.complete_json(messages, name, schema, callback)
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
  M.complete(messages, opts, function(err, text)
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

function M.decide(state, question_name, instructions, criteria, callback)
  local body = M.decide_body(state, question_name, instructions, criteria)
  return M.request_json("/systemone", body, function(err, decoded)
    if err then
      callback(err)
      return
    end
    local answers = decoded.answers
    local ans = type(answers) == "table" and answers[question_name] or nil
    local noul = type(ans) == "table" and ans.noul or nil
    if type(noul) ~= "number" then
      callback("bad decision")
      return
    end
    callback(nil, noul)
  end)
end

function M.stream(messages, handlers)
  handlers = handlers or {}
  local auth = M.auth_config()
  local body_path = write_body_file(M.chat_body(messages, { stream = true }))
  local header_path = vim.fn.tempname()
  local args = M.curl_args("POST", "/chat/completions", body_path, true, auth ~= nil, header_path)
  local parser = sse.new()
  local saw_reasoning = false
  local saw_content = false
  local full_text = ""
  -- For SSE streams only the tail is kept: the final check needs the last event
  -- or error body, not the whole reply. Non-SSE bodies stay whole so the final
  -- JSON fallback can still decode a large single response.
  local raw = ""
  local saw_sse = false
  local stopped = false
  local finished = false
  local job = nil

  local function handle_chunk(chunk)
    if stopped or finished then
      return
    end
    local events = sse.feed(parser, chunk)
    if #events > 0 then
      saw_sse = true
    end
    raw = raw .. chunk
    if saw_sse and #raw > RAW_TAIL_BYTES * 2 then
      raw = raw:sub(-RAW_TAIL_BYTES)
    end
    for _, ev in ipairs(events) do
      if stopped or finished then
        break
      end
      if ev.kind == "reasoning" then
        if not saw_reasoning then
          saw_reasoning = true
          if handlers.on_reasoning then
            handlers.on_reasoning()
          end
        end
      elseif ev.kind == "content" then
        saw_content = true
        full_text = full_text .. ev.text
        if handlers.on_content then
          handlers.on_content(ev.text)
        end
      elseif ev.kind == "done" then
        finished = true
        if handlers.on_done then
          handlers.on_done(full_text)
        end
      elseif ev.kind == "error" then
        finished = true
        if handlers.on_error then
          handlers.on_error(ev.text)
        end
      end
    end
  end

  local sys_opts = {
    text = true,
    stdout = function(_, data)
      if stopped then
        return
      end
      if data then
        vim.schedule(function()
          handle_chunk(data)
        end)
      else
        vim.schedule(function()
          if parser.buffer ~= "" then
            handle_chunk("\n")
          end
        end)
      end
    end,
  }
  if auth then
    sys_opts.stdin = auth
  end

  job = vim.system(args, sys_opts, function(res)
    local status = read_http_status(header_path)
    remove_file(body_path)
    remove_file(header_path)
    body_path = nil
    header_path = nil
    vim.schedule(function()
      if stopped or finished then
        return
      end
      finished = true
      if res.code ~= 0 then
        if handlers.on_error then
          handlers.on_error("offline")
        end
        return
      end

      local ok, decoded = pcall(vim.json.decode, raw)
      if status and (status < 200 or status >= 300) then
        if handlers.on_error then
          handlers.on_error(M.extract_error(ok and decoded or nil, status))
        end
        return
      end

      if not saw_content and ok and type(decoded) == "table" then
        local content = extract_content(decoded)
        if content ~= nil then
          if handlers.on_done then
            handlers.on_done(content)
          end
          return
        end
      end

      if handlers.on_error then
        if ok and type(decoded) == "table" then
          if extract_message(decoded) then
            handlers.on_error(M.extract_error(decoded, status))
          elseif type(decoded.choices) == "table" then
            handlers.on_error("empty reply")
          else
            handlers.on_error(M.extract_error(decoded, status))
          end
        else
          handlers.on_error("stream ended early")
        end
      end
    end)
  end)

  return {
    stop = function()
      if stopped then
        return
      end
      stopped = true
      if job then
        pcall(job.kill, job, "sigterm")
      end
      remove_file(body_path)
      remove_file(header_path)
      body_path = nil
      header_path = nil
    end,
  }
end

local function is_unsupported_models_err(err)
  if err == "bad json" or err == "bad models response" then
    return true
  end
  if type(err) ~= "string" then
    return false
  end
  local code = err:match("^HTTP (%d%d%d)")
  return code == "404" or code == "405" or code == "501"
end

function M.check_models(callback)
  M.models(function(err, ids)
    if err then
      if is_unsupported_models_err(err) then
        callback(false, "/models not supported (" .. err .. ")", "warn")
      elseif err == "offline" then
        callback(false, "Can't reach provider: " .. err, "error")
      else
        callback(false, err, "error")
      end
      return
    end

    local wanted = config.options.provider.model
    for _, id in ipairs(ids) do
      if id == wanted then
        callback(true, wanted .. " is available", "ok")
        return
      end
    end
    callback(false, wanted .. " is not listed by provider", "warn")
  end)
end

return M
