local config = require("piwright.config")
local sse = require("piwright.sse")

local M = {}

local function missing_key_err()
  return config.options.api_key_env .. " is not set"
end

local function parse_http_response(stdout)
  stdout = stdout or ""
  local body, code_str = stdout:match("^(.*)\n(%d%d%d)$")
  if not code_str then
    return stdout, tonumber(vim.trim(stdout))
  end
  return body, tonumber(code_str)
end

local function extract_error(decoded, status)
  if type(decoded) == "table" then
    if type(decoded.error) == "table" and decoded.error.message and decoded.error.message ~= vim.NIL then
      return tostring(decoded.error.message)
    end
    if type(decoded.detail) == "table" and decoded.detail.message and decoded.detail.message ~= vim.NIL then
      return tostring(decoded.detail.message)
    end
    if type(decoded.detail) == "string" and decoded.detail ~= "" then
      return decoded.detail
    end
  end
  return "HTTP " .. tostring(status or "error")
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

function M.chat_body(messages, opts)
  opts = opts or {}
  local body = {
    model = config.options.model,
    messages = messages,
    stream = opts.stream == true,
  }
  local effort = config.options.reasoning_effort
  if effort ~= nil and effort ~= "none" then
    body.reasoning_effort = effort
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
  local key = os.getenv(config.options.api_key_env)
  if not key or key == "" then
    return nil
  end
  return key
end

function M.auth_config(key)
  local token = key or M.api_key() or ""
  return 'header = "Authorization: Bearer ' .. token .. '"\n'
end

function M.curl_args(method, path, body_path, stream)
  local timeout = tostring(config.options.timeout_seconds)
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
  args[#args + 1] = config.options.base_url .. path
  args[#args + 1] = "-H"
  args[#args + 1] = "Content-Type: application/json"
  if not stream then
    args[#args + 1] = "-w"
    args[#args + 1] = "\n%{http_code}"
  end
  args[#args + 1] = "-K"
  args[#args + 1] = "-"
  if body_path then
    args[#args + 1] = "--data-binary"
    args[#args + 1] = "@" .. body_path
  end
  return args
end

local function request(method, path, body, callback)
  local key = M.api_key()
  if not key then
    vim.schedule(function()
      callback(missing_key_err())
    end)
    return
  end

  local body_path = body and write_body_file(body) or nil
  local args = M.curl_args(method, path, body_path, false)

  vim.system(args, { stdin = M.auth_config(key), text = true }, function(res)
    remove_file(body_path)
    vim.schedule(function()
      if res.code ~= 0 then
        callback("offline")
        return
      end

      local raw, status = parse_http_response(res.stdout)
      local ok, decoded = pcall(vim.json.decode, raw)
      if not status or status < 200 or status >= 300 then
        callback(extract_error(ok and decoded or nil, status))
        return
      end

      if not ok or type(decoded) ~= "table" then
        callback("bad json")
        return
      end

      callback(nil, decoded)
    end)
  end)
end

function M.models(callback)
  request("GET", "/models", nil, function(err, decoded)
    if err then
      callback(err)
      return
    end
    local ids = {}
    if type(decoded.data) == "table" then
      for _, item in ipairs(decoded.data) do
        if type(item) == "table" and type(item.id) == "string" then
          ids[#ids + 1] = item.id
        end
      end
    end
    callback(nil, ids)
  end)
end

function M.request_json(path, body, callback)
  request("POST", path, body, callback)
end

function M.complete(messages, opts, callback)
  local chat_opts = vim.tbl_extend("force", opts or {}, { stream = false })
  M.request_json("/chat/completions", M.chat_body(messages, chat_opts), function(err, decoded)
    if err then
      callback(err)
      return
    end
    local content = nil
    if type(decoded.choices) == "table" and type(decoded.choices[1]) == "table" then
      local msg = decoded.choices[1].message
      if type(msg) == "table" then
        content = msg.content
      end
    end
    if content == nil or content == vim.NIL then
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
  M.request_json("/systemone", body, function(err, decoded)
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
  local key = M.api_key()
  if not key then
    vim.schedule(function()
      if handlers.on_error then
        handlers.on_error(missing_key_err())
      end
    end)
    return { stop = function() end }
  end

  local body_path = write_body_file(M.chat_body(messages, { stream = true }))
  local args = M.curl_args("POST", "/chat/completions", body_path, true)
  local parser = sse.new()
  local saw_reasoning = false
  local full_text = ""
  local raw = ""
  local stopped = false
  local finished = false
  local job = nil

  local function handle_chunk(chunk)
    if stopped or finished then
      return
    end
    raw = raw .. chunk
    local events = sse.feed(parser, chunk)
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

  job = vim.system(args, {
    stdin = M.auth_config(key),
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
  }, function(res)
    remove_file(body_path)
    body_path = nil
    vim.schedule(function()
      if stopped or finished then
        return
      end
      finished = true
      if handlers.on_error then
        local ok, decoded = pcall(vim.json.decode, raw)
        if res.code ~= 0 then
          handlers.on_error("offline")
        elseif ok and type(decoded) == "table" then
          handlers.on_error(extract_error(decoded))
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
      body_path = nil
    end,
  }
end

function M.check_models(callback)
  if not M.api_key() then
    vim.schedule(function()
      callback(false, missing_key_err())
    end)
    return
  end

  M.models(function(err, ids)
    if err then
      if err == missing_key_err() then
        callback(false, err)
      else
        callback(false, "Can't reach SubQ: " .. err)
      end
      return
    end

    local wanted = config.options.model
    for _, id in ipairs(ids) do
      if id == wanted then
        callback(true, wanted .. " is available")
        return
      end
    end
    callback(false, wanted .. " is not available for this API key")
  end)
end

return M
