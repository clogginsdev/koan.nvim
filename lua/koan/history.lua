local M = {}

local MAX_RECORDS = 100

function M.path()
  return vim.fn.stdpath("data") .. "/koan/history.json"
end

local cache = { path = nil, records = nil }
local pending = false
local write_timer = nil

local function read_records(path)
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

local function records()
  local path = M.path()
  if cache.path ~= path or cache.records == nil then
    cache.path = path
    cache.records = read_records(path)
    pending = false
  end
  return cache.records
end

function M.load()
  return vim.deepcopy(records())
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

local function write_path(path, data)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local tmp = path .. ".tmp"
  local fd = vim.uv.fs_open(tmp, "w", 420)
  if not fd then
    return
  end
  vim.uv.fs_write(fd, data, 0)
  vim.uv.fs_close(fd)
  pcall(vim.uv.fs_rename, tmp, path)
end

local function write_async()
  local path, recs = cache.path, cache.records
  if not path or not recs then
    return
  end
  local data = vim.json.encode(recs)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local tmp = path .. ".tmp"
  vim.uv.fs_open(tmp, "w", 420, function(open_err, fd)
    if open_err or not fd then
      return
    end
    vim.uv.fs_write(fd, data, 0, function()
      vim.uv.fs_close(fd, function()
        pcall(vim.uv.fs_rename, tmp, path)
      end)
    end)
  end)
end

function M.flush()
  if write_timer then
    pcall(write_timer.stop, write_timer)
    pcall(write_timer.close, write_timer)
    write_timer = nil
  end
  if pending and cache.path and cache.records then
    write_path(cache.path, vim.json.encode(cache.records))
    pending = false
  end
end

local function schedule_write()
  pending = true
  if write_timer then
    return
  end
  write_timer = vim.uv.new_timer()
  write_timer:start(
    100,
    0,
    vim.schedule_wrap(function()
      if write_timer then
        pcall(write_timer.stop, write_timer)
        pcall(write_timer.close, write_timer)
        write_timer = nil
      end
      write_async()
    end)
  )
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("KoanHistory", { clear = true }),
  callback = M.flush,
})

function M.save(thread)
  if not thread then
    return
  end

  local record = serialize_thread(thread)
  local existing = records()
  local updated = { record }
  for _, old in ipairs(existing) do
    if old.id ~= record.id then
      updated[#updated + 1] = old
      if #updated >= MAX_RECORDS then
        break
      end
    end
  end

  cache.records = updated
  schedule_write()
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
    vim.notify("koan: no saved threads", vim.log.levels.INFO)
    return
  end

  table.sort(records, function(a, b)
    return (a.created or 0) > (b.created or 0)
  end)

  vim.ui.select(records, {
    prompt = "Koan history",
    format_item = format_record,
  }, function(choice)
    if choice and on_choice then
      on_choice(choice)
    end
  end)
end

return M
