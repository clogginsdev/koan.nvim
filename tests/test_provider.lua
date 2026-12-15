local h = require("helpers")
local config = require("koan.config")
local health = require("koan.health")
local provider = require("koan.provider")

local T = {}

local function with_env(var, val, fn)
  local prev = vim.env[var]
  vim.env[var] = val
  local ok, err = pcall(fn)
  vim.env[var] = prev
  if not ok then
    error(err)
  end
end

local function wait_done(flag)
  h.ok(vim.wait(1000, flag, 5), "timed out waiting for scheduled callback")
end

local function sorted_keys(tbl)
  local keys = vim.tbl_keys(tbl)
  table.sort(keys)
  return keys
end

function T.chat_body_defaults_no_temperature_and_preserves_order()
  config.setup()
  local messages = {
    { role = "system", content = "sys" },
    { role = "user", content = "file" },
    { role = "user", content = "q" },
  }
  local body = provider.chat_body(messages)
  h.eq(body.model, "subq-savant-1.4")
  h.eq(body.messages, messages)
  h.eq(body.stream, false)
  h.eq(body.max_tokens, 4096)
  h.eq(body.temperature, nil)
  h.eq(body.reasoning_effort, nil)
  h.eq(body.response_format, nil)
end

function T.chat_body_unknown_model_sends_only_standard_fields()
  config.setup({
    provider = {
      base_url = "https://api.openai.com/v1",
      model = "gpt-4o-mini",
      api_key_env = "OPENAI_API_KEY",
    },
    reasoning_effort = "high",
  })
  local messages = { { role = "user", content = "hi" } }
  local body = provider.chat_body(messages, { temperature = 0.7 })
  h.eq(sorted_keys(body), { "max_tokens", "messages", "model", "stream" })
  h.eq(body.model, "gpt-4o-mini")
  h.eq(body.stream, false)
  h.eq(body.max_tokens, 4096)
  h.eq(body.reasoning_effort, nil)
  h.eq(body.temperature, nil)
  h.eq(body.response_format, nil)
  h.eq(body.max_completion_tokens, nil)
  config.setup()
end

function T.chat_body_luna_models_use_max_completion_tokens()
  local messages = { { role = "user", content = "hi" } }
  for _, model in ipairs({ "gpt-6-luna", "gpt-5.6-luna" }) do
    config.setup({
      provider = {
        base_url = "https://api.openai.com/v1",
        model = model,
        api_key_env = "OPENAI_API_KEY",
      },
    })
    local body = provider.chat_body(messages)
    h.eq(sorted_keys(body), { "max_completion_tokens", "messages", "model", "stream" })
    h.eq(body.max_completion_tokens, 4096)
    h.eq(body.max_tokens, nil)

    local override = provider.chat_body(messages, { max_tokens = 512 })
    h.eq(override.max_completion_tokens, 512)
    h.eq(override.max_tokens, nil)
  end

  config.setup({
    provider = {
      base_url = "https://api.openai.com/v1",
      model = "gpt-4o-mini",
      api_key_env = "OPENAI_API_KEY",
    },
  })
  local normal = provider.chat_body(messages)
  h.eq(sorted_keys(normal), { "max_tokens", "messages", "model", "stream" })
  h.eq(normal.max_tokens, 4096)
  h.eq(normal.max_completion_tokens, nil)
  config.setup()
end

function T.chat_body_stream_effort_and_response_format()
  config.setup({ reasoning_effort = "high" })
  local rf = {
    type = "json_schema",
    json_schema = { name = "steps", strict = true, schema = { type = "object" } },
  }
  local body = provider.chat_body({ { role = "user", content = "hi" } }, {
    stream = true,
    response_format = rf,
  })
  h.eq(body.stream, true)
  h.eq(body.max_tokens, 4096)
  h.eq(body.reasoning_effort, "high")
  h.eq(body.response_format, rf)
  h.eq(body.temperature, nil)

  config.options.reasoning_effort = "none"
  local body2 = provider.chat_body({ { role = "user", content = "hi" } })
  h.eq(body2.reasoning_effort, nil)
  h.eq(body2.max_tokens, 4096)
  config.setup()
end

function T.decide_body_shape()
  config.setup()
  local criteria = { ["true"] = "yes", ["false"] = "no" }
  local body = provider.decide_body("state text", "has_code", "check it", criteria)
  h.eq(body, {
    model = "subq-snap-1.2",
    state = "state text",
    questions = {
      has_code = {
        type = "noul",
        instructions = "check it",
        criteria = criteria,
      },
    },
  })
end

function T.curl_args_and_auth_when_key_present_or_missing()
  config.setup({ timeout_seconds = 25 })
  with_env("SUBQ_API_KEY", "test-key-present", function()
    local non_stream = provider.curl_args("POST", "/chat/completions", "/tmp/body.json", false)
    local joined = table.concat(non_stream, " ")
    h.ok(not joined:find("Bearer", 1, true), "argv must not contain Bearer")
    h.ok(not joined:find("test-key-present", 1, true), "argv must not contain API key")
    h.ok(not vim.tbl_contains(non_stream, "-N"))
    h.ok(vim.tbl_contains(non_stream, "--max-time"))
    h.ok(vim.tbl_contains(non_stream, "--connect-timeout"))
    h.ok(vim.tbl_contains(non_stream, "-w"))
    h.ok(vim.tbl_contains(non_stream, "-K"))
    h.ok(vim.tbl_contains(non_stream, "@/tmp/body.json"))

    local streaming = provider.curl_args("POST", "/chat/completions", "/tmp/body.json", true)
    h.ok(vim.tbl_contains(streaming, "-N"))
    h.ok(not vim.tbl_contains(streaming, "--max-time"))
    h.ok(vim.tbl_contains(streaming, "--connect-timeout"))
    h.ok(not vim.tbl_contains(streaming, "-w"))
    h.ok(vim.tbl_contains(streaming, "-K"))

    local get_args = provider.curl_args("GET", "/models", nil, false)
    h.ok(not vim.tbl_contains(get_args, "--data-binary"))

    local auth = provider.auth_config()
    h.ok(type(auth) == "string" and auth:find("Authorization: Bearer ", 1, true) ~= nil)
  end)

  for _, val in ipairs({ nil, "" }) do
    with_env("SUBQ_API_KEY", val, function()
      h.eq(provider.api_key(), nil)
      h.eq(provider.auth_config(), nil)
      local args = provider.curl_args("POST", "/chat/completions", "/tmp/body.json", false)
      local joined = table.concat(args, " ")
      h.ok(not vim.tbl_contains(args, "-K"), "must omit -K when key is missing or empty")
      h.ok(not joined:find("Bearer", 1, true), "must not contain Bearer")
    end)
  end
  config.setup()
end

function T.missing_or_empty_api_key_sends_request_without_auth()
  config.setup({
    provider = {
      base_url = "http://127.0.0.1:11434/v1",
      model = "qwen2.5-coder:7b",
      api_key_env = "OLLAMA_API_KEY",
    },
  })
  local orig_system = vim.system
  local calls = {}

  vim.system = function(args, opts, on_exit)
    calls[#calls + 1] = { args = args, opts = opts }
    if opts.stdout then
      opts.stdout(nil, 'data: {"choices":[{"delta":{"content":"local ok"}}]}\ndata: [DONE]\n')
      opts.stdout(nil, nil)
      on_exit({ code = 0 })
    else
      on_exit({ code = 0, stdout = '{"choices":[{"message":{"content":"local ok"}}]}\n200' })
    end
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("OLLAMA_API_KEY", nil, function()
      local got_err, got_text
      provider.complete({ { role = "user", content = "hi" } }, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_text ~= nil or got_err ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(got_text, "local ok")
      h.eq(calls[1].opts.stdin, nil)
      h.ok(not vim.tbl_contains(calls[1].args, "-K"))

      local done_text, stream_err
      provider.stream({ { role = "user", content = "hi" } }, {
        on_done = function(t)
          done_text = t
        end,
        on_error = function(e)
          stream_err = e
        end,
      })
      wait_done(function()
        return done_text ~= nil or stream_err ~= nil
      end)
      h.eq(stream_err, nil)
      h.eq(done_text, "local ok")
      h.eq(calls[2].opts.stdin, nil)
      h.ok(not vim.tbl_contains(calls[2].args, "-K"))
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.request_json_complete_decide_and_check_models_with_stub()
  config.setup()
  local orig_system = vim.system
  local next_res = nil
  local last_args = nil
  local last_opts = nil

  vim.system = function(args, opts, on_exit)
    last_args = args
    last_opts = opts
    on_exit(next_res)
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("SUBQ_API_KEY", "stub-token", function()
      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"think about it"}}]}\n200' }
      local got_err, got_text
      provider.complete({ { role = "user", content = "hi" } }, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_text ~= nil or got_err ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(got_text, "think about it")
      h.ok(type(last_opts.stdin) == "string" and last_opts.stdin:find("Authorization: Bearer ", 1, true) ~= nil)
      local body_flag = last_args[#last_args]
      h.eq(vim.fn.filereadable(body_flag:sub(2)), 0, "temp file must be deleted on exit")

      next_res = { code = 0, stdout = '{"error":{"message":"invalid API key"}}\n401' }
      got_err, got_text = nil, nil
      provider.complete({}, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 401: invalid API key")

      next_res = { code = 0, stdout = '{"error":{"message":"model not found"}}\n404' }
      got_err = nil
      provider.complete({}, {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 404: model not found")

      next_res = { code = 0, stdout = '{"error":{"message":"rate limit exceeded"}}\n429' }
      got_err = nil
      provider.complete({}, {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 429: rate limit exceeded")

      next_res = { code = 7, stdout = "" }
      got_err = nil
      provider.complete({}, {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "offline")

      next_res = { code = 0, stdout = '{"answers":{"has_code":{"type":"noul","noul":0.85}}}\n200' }
      local prob
      provider.decide("s", "has_code", "i", {}, function(e, p)
        got_err, prob = e, p
      end)
      wait_done(function()
        return prob ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(prob, 0.85)

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":null}}]}\n200' }
      got_err, got_text = nil, nil
      provider.complete({}, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "empty reply")

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"{\\"items\\":[1]}"}}]}\n200' }
      local got_tbl
      got_err = nil
      provider.complete_json({}, "steps", { type = "object" }, function(e, tbl)
        got_err, got_tbl = e, tbl
      end)
      wait_done(function()
        return got_tbl ~= nil or got_err ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(got_tbl, { items = { 1 } })

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"not json"}}]}\n200' }
      got_err, got_tbl = nil, nil
      provider.complete_json({}, "steps", { type = "object" }, function(e, tbl)
        got_err, got_tbl = e, tbl
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "bad json")

      next_res = { code = 0, stdout = '{"detail":{"message":"invalid state"}}\n422' }
      got_err = nil
      provider.decide("s", "has_code", "i", {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 422: invalid state")

      next_res = { code = 0, stdout = "upstream failed\n502" }
      got_err = nil
      provider.request_json("/chat/completions", {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 502")

      next_res = { code = 0, stdout = '{"data":[{"id":"other-model"}]}\n200' }
      local ok_m, msg_m, lvl_m
      provider.check_models(function(o, m, l)
        ok_m, msg_m, lvl_m = o, m, l
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(lvl_m, "warn")
      h.eq(msg_m, "subq-savant-1.4 is not listed by provider")

      next_res = { code = 0, stdout = '{"data":[{"id":"subq-savant-1.4"}]}\n200' }
      ok_m, msg_m, lvl_m = nil, nil, nil
      provider.check_models(function(o, m, l)
        ok_m, msg_m, lvl_m = o, m, l
      end)
      wait_done(function()
        return ok_m ~= nil
      end)
      h.eq(ok_m, true)
      h.eq(lvl_m, "ok")

      next_res = { code = 0, stdout = '{"error":{"message":"not found"}}\n404' }
      ok_m, msg_m, lvl_m = nil, nil, nil
      provider.check_models(function(o, m, l)
        ok_m, msg_m, lvl_m = o, m, l
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(lvl_m, "warn")

      next_res = { code = 0, stdout = "not json\n200" }
      ok_m, msg_m, lvl_m = nil, nil, nil
      provider.check_models(function(o, m, l)
        ok_m, msg_m, lvl_m = o, m, l
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(lvl_m, "warn")

      next_res = { code = 7, stdout = "" }
      ok_m, msg_m, lvl_m = nil, nil, nil
      provider.check_models(function(o, m, l)
        ok_m, msg_m, lvl_m = o, m, l
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(lvl_m, "error")
      h.eq(msg_m, "Can't reach provider: offline")
    end)
  end)

  vim.system = orig_system
  if not ok then
    error(err)
  end
end

function T.stream_callbacks_non_stream_fallback_stop_and_errors()
  config.setup()
  local orig_system = vim.system

  vim.system = function(_, opts, on_exit)
    opts.stdout(nil, 'data: {"choices":[{"delta":{"reasoning":"r1"}}]}\n')
    opts.stdout(nil, 'data: {"choices":[{"delta":{"reasoning":"r2","content":"hi "}}]}\n')
    opts.stdout(nil, 'data: {"choices":[{"delta":{"content":"there"}}]}\ndata: [DONE]\n')
    opts.stdout(nil, nil)
    on_exit({ code = 0 })
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("SUBQ_API_KEY", "stub-token", function()
      local reasoning_calls = 0
      local chunks = {}
      local done_text = nil
      provider.stream({}, {
        on_reasoning = function()
          reasoning_calls = reasoning_calls + 1
        end,
        on_content = function(t)
          chunks[#chunks + 1] = t
        end,
        on_done = function(full)
          done_text = full
        end,
      })
      wait_done(function()
        return done_text ~= nil
      end)
      h.eq(reasoning_calls, 1)
      h.eq(chunks, { "hi ", "there" })
      h.eq(done_text, "hi there")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, '{"choices":[{"message":{"content":"single json reply"}}]}')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local fallback_done, fallback_err = nil, nil
      provider.stream({}, {
        on_done = function(full)
          fallback_done = full
        end,
        on_error = function(e)
          fallback_err = e
        end,
      })
      wait_done(function()
        return fallback_done ~= nil or fallback_err ~= nil
      end)
      h.eq(fallback_err, nil)
      h.eq(fallback_done, "single json reply")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, '{"choices":[{"message":{"content":null}}]}')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local empty_err = nil
      provider.stream({}, {
        on_error = function(e)
          empty_err = e
        end,
      })
      wait_done(function()
        return empty_err ~= nil
      end)
      h.eq(empty_err, "empty reply")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, 'data: {"choices":[{"delta":{"content":"cut"}}]}\n')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local early_err = nil
      provider.stream({}, {
        on_error = function(e)
          early_err = e
        end,
      })
      wait_done(function()
        return early_err ~= nil
      end)
      h.eq(early_err, "stream ended early")

      vim.system = function(args, opts, on_exit)
        for i, a in ipairs(args) do
          if a == "-D" and args[i + 1] then
            vim.fn.writefile({ "HTTP/1.1 401 Unauthorized", "Content-Type: application/json", "" }, args[i + 1])
          end
        end
        opts.stdout(nil, '{"error":{"message":"invalid API key"}}')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local status_err = nil
      provider.stream({}, {
        on_error = function(e)
          status_err = e
        end,
      })
      wait_done(function()
        return status_err ~= nil
      end)
      h.eq(status_err, "HTTP 401: invalid API key")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, '{"error":{"message":"model not allowed","code":"model_not_allowed"}}')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local http_err = nil
      provider.stream({}, {
        on_error = function(e)
          http_err = e
        end,
      })
      wait_done(function()
        return http_err ~= nil
      end)
      h.eq(http_err, "model not allowed")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, nil)
        on_exit({ code = 28 })
        return { kill = function() end }
      end
      local net_err = nil
      provider.stream({}, {
        on_error = function(e)
          net_err = e
        end,
      })
      wait_done(function()
        return net_err ~= nil
      end)
      h.eq(net_err, "offline")

      local saved_stdout, saved_exit
      local killed = false
      vim.system = function(_, opts, on_exit)
        saved_stdout = opts.stdout
        saved_exit = on_exit
        return {
          kill = function()
            killed = true
          end,
        }
      end
      local got_after_stop = false
      local handle = provider.stream({}, {
        on_content = function()
          got_after_stop = true
        end,
        on_done = function()
          got_after_stop = true
        end,
        on_error = function()
          got_after_stop = true
        end,
      })
      handle.stop()
      saved_stdout(nil, 'data: {"choices":[{"delta":{"content":"late"}}]}\ndata: [DONE]\n')
      saved_exit({ code = 1 })
      vim.wait(50, function()
        return got_after_stop
      end, 5)
      h.eq(killed, true)
      h.eq(got_after_stop, false)
    end)
  end)

  vim.system = orig_system
  if not ok then
    error(err)
  end
end

function T.decide_parses_captured_snap_bodies_and_rejects_bad_noul()
  config.setup()
  local orig_system = vim.system
  local next_res = nil

  vim.system = function(_, _, on_exit)
    on_exit(next_res)
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("SUBQ_API_KEY", "stub-token", function()
      local cases = {
        {
          stdout = '{"answers":{"has_code":{"type":"noul","noul":0.9849}},"model":"subq-snap-1.2","usage":{"input_tokens":120,"output_tokens":0}}\n200',
          expected = 0.9849,
        },
        {
          stdout = '{"answers":{"has_code":{"type":"noul","noul":0.0018}},"model":"subq-snap-1.2","usage":{"input_tokens":110,"output_tokens":0}}\n200',
          expected = 0.0018,
        },
        {
          stdout = '{"answers":{"has_code":{"type":"noul","noul":0.084988921880722}},"model":"subq-snap-1.2"}\n200',
          expected = 0.084988921880722,
        },
      }

      for _, c in ipairs(cases) do
        next_res = { code = 0, stdout = c.stdout }
        local got_err, got_prob
        provider.decide("state", "has_code", "inst", {}, function(e, p)
          got_err, got_prob = e, p
        end)
        wait_done(function()
          return got_prob ~= nil or got_err ~= nil
        end)
        h.eq(got_err, nil)
        h.eq(got_prob, c.expected)
      end

      for _, bad in ipairs({
        '{"answers":{"has_code":{"type":"noul"}},"model":"subq-snap-1.2"}\n200',
        '{"answers":{"has_code":{"type":"noul","noul":"high"}},"model":"subq-snap-1.2"}\n200',
      }) do
        next_res = { code = 0, stdout = bad }
        local got_err, got_prob
        provider.decide("state", "has_code", "inst", {}, function(e, p)
          got_err, got_prob = e, p
        end)
        wait_done(function()
          return got_err ~= nil
        end)
        h.eq(got_err, "bad decision")
        h.eq(got_prob, nil)
      end
    end)
  end)

  vim.system = orig_system
  if not ok then
    error(err)
  end
end

function T.health_warns_on_missing_key_and_unsupported_models()
  config.setup({
    provider = {
      base_url = "http://127.0.0.1:11434/v1",
      model = "qwen2.5-coder:7b",
      api_key_env = "OLLAMA_API_KEY",
    },
  })
  local orig_health = vim.health
  local orig_system = vim.system
  local oks, warns, errors = {}, {}, {}

  vim.health = {
    start = function() end,
    ok = function(m)
      oks[#oks + 1] = m
    end,
    warn = function(m)
      warns[#warns + 1] = m
    end,
    error = function(m)
      errors[#errors + 1] = m
    end,
  }

  local next_res = { code = 0, stdout = '{"error":{"message":"not found"}}\n404' }
  vim.system = function(_, _, on_exit)
    on_exit(next_res)
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("OLLAMA_API_KEY", nil, function()
      health.check()
      h.eq(#errors, 0, "missing key and 404 /models must not error health")
      local joined_warns = table.concat(warns, "\n")
      h.ok(joined_warns:find("OLLAMA_API_KEY", 1, true) ~= nil, "missing key must warn")
      h.ok(joined_warns:find("/models", 1, true) ~= nil, "404 /models must warn")

      oks, warns, errors = {}, {}, {}
      next_res = { code = 0, stdout = '{"data":[{"id":"other"}]}\n200' }
      health.check()
      h.eq(#errors, 0, "unlisted model must warn, not error")
      h.ok(table.concat(warns, "\n"):find("qwen2.5-coder:7b", 1, true) ~= nil)

      oks, warns, errors = {}, {}, {}
      next_res = { code = 0, stdout = '{"data":[{"id":"qwen2.5-coder:7b"}]}\n200' }
      health.check()
      h.eq(#errors, 0)
      h.ok(table.concat(oks, "\n"):find("qwen2.5-coder:7b is available", 1, true) ~= nil)
    end)
  end)

  vim.health = orig_health
  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.auth_config_escapes_quotes_and_newlines()
  local auth = provider.auth_config('ab"cd\\ef\ngh')
  h.ok(auth ~= nil)
  h.eq(auth, 'header = "Authorization: Bearer ab\\"cd\\\\efgh"\n')
end


function T.stream_large_single_json_reply_is_not_truncated()
  config.setup()
  local orig_system = vim.system
  local big = string.rep("x", 30000)

  vim.system = function(_, opts, on_exit)
    opts.stdout(nil, '{"choices":[{"message":{"content":"' .. big .. '"}}]}')
    opts.stdout(nil, nil)
    on_exit({ code = 0 })
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("SUBQ_API_KEY", "stub-token", function()
      local done_text, stream_err
      provider.stream({}, {
        on_done = function(t)
          done_text = t
        end,
        on_error = function(e)
          stream_err = e
        end,
      })
      wait_done(function()
        return done_text ~= nil or stream_err ~= nil
      end)
      h.eq(stream_err, nil)
      h.eq(done_text, big)

      vim.system = function(_, opts, on_exit)
        local chunk = 'data: {"choices":[{"delta":{"content":"' .. string.rep("y", 20000) .. '"}}]}\n'
        opts.stdout(nil, chunk)
        opts.stdout(nil, "data: [DONE]\n")
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local streamed, streamed_err
      provider.stream({}, {
        on_done = function(t)
          streamed = t
        end,
        on_error = function(e)
          streamed_err = e
        end,
      })
      wait_done(function()
        return streamed ~= nil or streamed_err ~= nil
      end)
      h.eq(streamed_err, nil)
      h.eq(#streamed, 20000)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

return T
