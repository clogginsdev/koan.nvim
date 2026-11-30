local M = {}

local MAX_RECORDS = 100

function M.path()
  return vim.fn.stdpath("data") .. "/piwright/history.json"
end

function M.load()
  local path = M.path()
  if vim.fn.filereadable(path) == 0 then
    return {}
  end

  local ok_read, lines = pcall(vim.fn.readfile, path)
  if not ok_read or type(lines) ~= "table" then
    return {}
  end

  local ok_json, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_json or type(decoded) ~= "table" then
    return {}
  end

  return decoded
end

local function serialize_thread(thread)
  local turns = {}
  for _, turn in ipairs(thread.turns or {}) do
    turns[#turns + 1] = {
      role = turn.role,
      content = turn.content,
      kind = turn.kind,
    }
  end

  local selection = nil
  if thread.selection then
    selection = {
      start_line = thread.selection.start_line,
      end_line = thread.selection.end_line,
    }
  end

  return {
    id = thread.id,
    file = thread.file or "",
    source = thread.source or "sidebar",
    created = thread.created or os.time(),
    selection = selection,
    mode = thread.mode or "ask",
    turns = turns,
  }
end

function M.save(thread)
  if not thread then
    return
  end

  local record = serialize_thread(thread)
  local records = M.load()
  local updated = { record }
  for _, existing in ipairs(records) do
    if existing.id ~= record.id then
      updated[#updated + 1] = existing
      if #updated >= MAX_RECORDS then
        break
      end
    end
  end

  local path = M.path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile({ vim.json.encode(updated) }, path, "b")
end

local function first_user_message(record)
  for _, turn in ipairs(record.turns or {}) do
    if turn.role == "user" and type(turn.content) == "string" and turn.content ~= "" then
      local text = vim.trim(turn.content:gsub("%s+", " "))
      if vim.fn.strchars(text) > 50 then
        return vim.fn.strcharpart(text, 0, 50)
      end
      return text
    end
  end
  return ""
end

local function format_record(record)
  local stamp = os.date("%m-%d %H:%M", record.created or 0)
  local tail = vim.fn.fnamemodify(record.file or "", ":t")
  if tail == "" then
    tail = "[No Name]"
  end
  return string.format("%s  %s · %s", stamp, tail, first_user_message(record))
end

function M.pick(on_choice)
  local records = M.load()
  if #records == 0 then
    vim.notify("piwright: no saved threads", vim.log.levels.INFO)
    return
  end

  table.sort(records, function(a, b)
    return (a.created or 0) > (b.created or 0)
  end)

  vim.ui.select(records, {
    prompt = "Piwright history",
    format_item = format_record,
  }, function(choice)
    if choice and on_choice then
      on_choice(choice)
    end
  end)
end

return M
