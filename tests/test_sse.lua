local h = require("helpers")
local sse = require("piwright.sse")

local T = {}

function T.split_across_chunks()
  local p = sse.new()
  local ev1 = sse.feed(p, 'data: {"choices":[{"delta":{"con')
  h.eq(ev1, {})
  h.ok(p.buffer ~= "", "partial line should remain in buffer")

  local ev2 = sse.feed(p, 'tent":"hello"}}]}\n')
  h.eq(ev2, { { kind = "content", text = "hello" } })
  h.eq(p.buffer, "")
end

function T.reasoning_then_content_in_same_chunk()
  local p = sse.new()
  local line = 'data: {"choices":[{"delta":{"reasoning":"think","content":"answer"}}]}\n'
  local events = sse.feed(p, line)
  h.eq(events, {
    { kind = "reasoning", text = "think" },
    { kind = "content", text = "answer" },
  })
end

function T.done_and_crlf()
  local p = sse.new()
  local chunk = 'data: {"choices":[{"delta":{"reasoning":"step"}}]}\r\n'
    .. "\r\n"
    .. 'data: {"choices":[{"delta":{"content":"hi"}}]}\r\n'
    .. "data: [DONE]\r\n"
  local events = sse.feed(p, chunk)
  h.eq(events, {
    { kind = "reasoning", text = "step" },
    { kind = "content", text = "hi" },
    { kind = "done" },
  })
end

function T.error_event()
  local p = sse.new()
  local events = sse.feed(p, 'data: {"error":{"message":"rate limit"}}\n')
  h.eq(events, { { kind = "error", text = "rate limit" } })
end

function T.ignores_junk_comments_blank_and_nil_fields()
  local p = sse.new()
  local chunk = table.concat({
    "",
    ": keepalive comment",
    "event: message",
    "id: 42",
    "data: not valid json",
    'data: {"choices":[{"delta":{"reasoning":null,"content":null}}]}',
    'data: {"choices":[{"delta":{"reasoning":null,"content":"ok"}}]}',
    "",
  }, "\n")
  local events = sse.feed(p, chunk)
  h.eq(events, { { kind = "content", text = "ok" } })
end

return T
