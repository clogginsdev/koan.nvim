local h = require("helpers")
local config = require("piwright.config")
local subq = require("piwright.subq")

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

function T.chat_body_defaults_no_temperature_and_preserves_order()
  config.setup()
  local messages = {
    { role = "system", content = "sys" },
    { role = "user", content = "file" },
    { role = "user", content = "q" },
  }
  local body = subq.chat_body(messages)
  h.eq(body.model, "subq-savant-1.4")
  h.eq(body.messages, messages)
  h.eq(body.stream, false)
  h.eq(body.temperature, nil)
  h.eq(body.reasoning_effort, nil)
  h.eq(body.response_format, nil)
end

function T.chat_body_stream_effort_and_response_format()
  config.setup({ reasoning_effort = "high" })
  local rf = {
    type = "json_schema",
    json_schema = { name = "steps", strict = true, schema = { type = "object" } },
  }
  local body = subq.chat_body({ { role = "user", content = "hi" } }, {
    stream = true,
    response_format = rf,
  })
  h.eq(body.stream, true)
  h.eq(body.reasoning_effort, "high")
  h.eq(body.response_format, rf)
  h.eq(body.temperature, nil)

  config.options.reasoning_effort = "none"
  local body2 = subq.chat_body({ { role = "user", content = "hi" } })
  h.eq(body2.reasoning_effort, nil)
  config.setup()
end

function T.decide_body_shape()
  config.setup()
  local criteria = { ["true"] = "yes", ["false"] = "no" }
  local body = subq.decide_body("state text", "has_code", "check it", criteria)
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

function T.curl_args_never_contains_bearer_or_key()
  config.setup({ timeout_seconds = 25 })
  with_env("SUBQ_API_KEY", "secret-key-xyz", function()
    local non_stream = subq.curl_args("POST", "/chat/completions", "/tmp/body.json", false)
    local joined = table.concat(non_stream, " ")
    h.ok(not joined:find("Bearer", 1, true), "argv must not contain Bearer")
    h.ok(not joined:find("secret-key-xyz", 1, true), "argv must not contain API key")
    h.ok(not vim.tbl_contains(non_stream, "-N"))
    h.ok(vim.tbl_contains(non_stream, "--max-time"))
    h.ok(vim.tbl_contains(non_stream, "--connect-timeout"))
    h.ok(vim.tbl_contains(non_stream, "-w"))
    h.ok(vim.tbl_contains(non_stream, "-K"))
    h.ok(vim.tbl_contains(non_stream, "@/tmp/body.json"))

    local streaming = subq.curl_args("POST", "/chat/completions", "/tmp/body.json", true)
    h.ok(vim.tbl_contains(streaming, "-N"))
    h.ok(not vim.tbl_contains(streaming, "--max-time"))
    h.ok(vim.tbl_contains(streaming, "--connect-timeout"))
    h.ok(not vim.tbl_contains(streaming, "-w"))

    local get_args = subq.curl_args("GET", "/models", nil, false)
    h.ok(not vim.tbl_contains(get_args, "--data-binary"))
  end)
  config.setup()
end

function T.auth_config_has_header()
  config.setup()
  with_env("SUBQ_API_KEY", "sk-test-123", function()
    h.eq(subq.auth_config(), 'header = "Authorization: Bearer sk-test-123"\n')
  end)
end

function T.missing_api_key_skips_curl()
  config.setup()
  local orig_system = vim.system
  local called_system = false
  vim.system = function()
    called_system = true
  end

  local ok, err = pcall(function()
    with_env("SUBQ_API_KEY", nil, function()
      local got_err = nil
      subq.models(function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "SUBQ_API_KEY is not set")

      local check_ok, check_msg = nil, nil
      subq.check_models(function(o, m)
        check_ok, check_msg = o, m
      end)
      wait_done(function()
        return check_msg ~= nil
      end)
      h.eq(check_ok, false)
      h.eq(check_msg, "SUBQ_API_KEY is not set")

      local stream_err = nil
      subq.stream({}, {
        on_error = function(e)
          stream_err = e
        end,
      })
      wait_done(function()
        return stream_err ~= nil
      end)
      h.eq(stream_err, "SUBQ_API_KEY is not set")
      h.eq(called_system, false)
    end)
  end)

  vim.system = orig_system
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
    with_env("SUBQ_API_KEY", "sk-stub", function()
      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"think about it"}}]}\n200' }
      local got_err, got_text
      subq.complete({ { role = "user", content = "hi" } }, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_text ~= nil or got_err ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(got_text, "think about it")
      h.eq(last_opts.stdin, 'header = "Authorization: Bearer sk-stub"\n')
      local body_flag = last_args[#last_args]
      h.eq(vim.fn.filereadable(body_flag:sub(2)), 0, "temp file must be deleted on exit")

      next_res = { code = 0, stdout = '{"error":{"message":"bad auth"}}\n401' }
      got_err, got_text = nil, nil
      subq.complete({}, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "bad auth")

      next_res = { code = 7, stdout = "" }
      got_err = nil
      subq.complete({}, {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "offline")

      next_res = { code = 0, stdout = '{"answers":{"has_code":{"type":"noul","noul":0.85}}}\n200' }
      local prob
      subq.decide("s", "has_code", "i", {}, function(e, p)
        got_err, prob = e, p
      end)
      wait_done(function()
        return prob ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(prob, 0.85)

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":null}}]}\n200' }
      got_err, got_text = nil, nil
      subq.complete({}, {}, function(e, t)
        got_err, got_text = e, t
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "empty reply")

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"{\\"items\\":[1]}"}}]}\n200' }
      local got_tbl
      got_err = nil
      subq.complete_json({}, "steps", { type = "object" }, function(e, tbl)
        got_err, got_tbl = e, tbl
      end)
      wait_done(function()
        return got_tbl ~= nil or got_err ~= nil
      end)
      h.eq(got_err, nil)
      h.eq(got_tbl, { items = { 1 } })

      next_res = { code = 0, stdout = '{"choices":[{"message":{"content":"not json"}}]}\n200' }
      got_err, got_tbl = nil, nil
      subq.complete_json({}, "steps", { type = "object" }, function(e, tbl)
        got_err, got_tbl = e, tbl
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "bad json")

      next_res = { code = 0, stdout = '{"detail":{"message":"invalid state"}}\n422' }
      got_err = nil
      subq.decide("s", "has_code", "i", {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "invalid state")

      next_res = { code = 0, stdout = "upstream failed\n502" }
      got_err = nil
      subq.request_json("/chat/completions", {}, function(e)
        got_err = e
      end)
      wait_done(function()
        return got_err ~= nil
      end)
      h.eq(got_err, "HTTP 502")

      next_res = { code = 0, stdout = '{"data":[{"id":"other-model"}]}\n200' }
      local ok_m, msg_m
      subq.check_models(function(o, m)
        ok_m, msg_m = o, m
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(msg_m, "subq-savant-1.4 is not available for this API key")

      next_res = { code = 0, stdout = '{"data":[{"id":"subq-savant-1.4"}]}\n200' }
      ok_m, msg_m = nil, nil
      subq.check_models(function(o, m)
        ok_m, msg_m = o, m
      end)
      wait_done(function()
        return ok_m ~= nil
      end)
      h.eq(ok_m, true)

      next_res = { code = 7, stdout = "" }
      ok_m, msg_m = nil, nil
      subq.check_models(function(o, m)
        ok_m, msg_m = o, m
      end)
      wait_done(function()
        return msg_m ~= nil
      end)
      h.eq(ok_m, false)
      h.eq(msg_m, "Can't reach SubQ: offline")
    end)
  end)

  vim.system = orig_system
  if not ok then
    error(err)
  end
end

function T.stream_callbacks_stop_and_errors()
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
    with_env("SUBQ_API_KEY", "sk-stub", function()
      local reasoning_calls = 0
      local chunks = {}
      local done_text = nil
      subq.stream({}, {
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
        opts.stdout(nil, 'data: {"choices":[{"delta":{"content":"cut"}}]}\n')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local early_err = nil
      subq.stream({}, {
        on_error = function(e)
          early_err = e
        end,
      })
      wait_done(function()
        return early_err ~= nil
      end)
      h.eq(early_err, "stream ended early")

      vim.system = function(_, opts, on_exit)
        opts.stdout(nil, '{"error":{"message":"model not allowed","code":"model_not_allowed"}}')
        opts.stdout(nil, nil)
        on_exit({ code = 0 })
        return { kill = function() end }
      end
      local http_err = nil
      subq.stream({}, {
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
      subq.stream({}, {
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
      local handle = subq.stream({}, {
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
    with_env("SUBQ_API_KEY", "sk-stub", function()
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
        subq.decide("state", "has_code", "inst", {}, function(e, p)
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
        subq.decide("state", "has_code", "inst", {}, function(e, p)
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

return T
