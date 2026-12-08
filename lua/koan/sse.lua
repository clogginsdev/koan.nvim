local M = {}

local function present(value)
  return value ~= nil and value ~= vim.NIL
end

function M.new()
  return { buffer = "" }
end

function M.feed(parser, chunk)
  local events = {}
  if not chunk or chunk == "" then
    return events
  end

  parser.buffer = parser.buffer .. chunk

  local start = 1
  while true do
    local nl = parser.buffer:find("\n", start, true)
    if not nl then
      break
    end

    local line = parser.buffer:sub(start, nl - 1)
    if line:sub(-1) == "\r" then
      line = line:sub(1, -2)
    end
    start = nl + 1

    if vim.startswith(line, "data:") then
      local payload = line:sub(6)
      if payload:sub(1, 1) == " " then
        payload = payload:sub(2)
      end

      if vim.trim(payload) == "[DONE]" then
        events[#events + 1] = { kind = "done" }
      else
        local ok, decoded = pcall(vim.json.decode, payload)
        if ok and type(decoded) == "table" then
          if present(decoded.error) then
            local message = "stream error"
            if type(decoded.error) == "table" and present(decoded.error.message) then
              message = tostring(decoded.error.message)
            elseif type(decoded.error) == "string" then
              message = decoded.error
            end
            events[#events + 1] = { kind = "error", text = message }
          end

          local choices = decoded.choices
          if type(choices) == "table" and type(choices[1]) == "table" then
            local delta = choices[1].delta
            if type(delta) == "table" then
              if present(delta.reasoning) and type(delta.reasoning) == "string" and delta.reasoning ~= "" then
                events[#events + 1] = { kind = "reasoning", text = delta.reasoning }
              end
              if present(delta.content) and type(delta.content) == "string" and delta.content ~= "" then
                events[#events + 1] = { kind = "content", text = delta.content }
              end
            end
          end
        end
      end
    end
  end

  parser.buffer = parser.buffer:sub(start)
  return events
end

return M
