local M = {}

local MAX_RECORDS = 100

function M.path()
  return vim.fn.stdpath("data") .. "/koan/history.json"
end

local pending = {}

local function read_records(path)
  local stat, _, code = vim.uv.fs_stat(path)
  if not stat then
    return code == "ENOENT" and {} or nil
  end
  if stat.type ~= "file" then
    return nil
  end

  local ok_read, lines = pcall(vim.fn.readfile, path)
  if not ok_read or type(lines) ~= "table" then
    return nil
  end

  local ok_json, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok_json or not vim.islist(decoded) then
    return {}, "corrupt"
  end

  return decoded
end

local function merge(new, old)
  local records, seen = {}, {}
  for _, batch in ipairs({ new, old }) do
    for _, record in ipairs(batch) do
      if type(record) == "table" and record.id and not seen[record.id] then
        seen[record.id] = true
        records[#records + 1] = record
        if #records == MAX_RECORDS then
          return records
        end
      end
    end
  end
  return records
end

function M.load()
  local path = M.path()
  local batch = pending[path]
  return merge(batch and vim.deepcopy(batch.records) or {}, read_records(path) or {})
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
      digest = thread.selection.lines and vim.fn.sha256(table.concat(thread.selection.lines, "\n")),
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

-- Publish a nonempty directory atomically. Recovery only removes the dead
-- owner's marker; rmdir cannot remove a replacement writer's nonempty lock.
local function acquire(lock)
  local uv = vim.uv
  local entries = uv.fs_scandir(lock)
  if entries then
    local owner = uv.fs_scandir_next(entries)
    if owner then
      local pid = tonumber(owner)
      if not pid or pid <= 0 or pid > 2147483647 then
        return
      end
      local _, _, code = uv.kill(pid, 0)
      if code ~= "ESRCH" then
        return
      end
      uv.fs_rmdir(lock .. "/" .. owner)
    end
    uv.fs_rmdir(lock)
  end
  local staging = uv.fs_mkdtemp(lock .. ".XXXXXX")
  if not staging then
    return
  end
  local marker = "/" .. uv.os_getpid()
  local function remove(dir)
    uv.fs_rmdir(dir .. marker)
    uv.fs_rmdir(dir)
  end
  if not uv.fs_mkdir(staging .. marker, 448) or not uv.fs_rename(staging, lock) then
    remove(staging)
    return
  end
  return function() remove(lock) end
end

-- The lock covers the read as well as the rename. Only merge our edits,
-- never a cached copy of other editors' records.
local function write(path, batch)
  if batch.writing then
    return
  end
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local release = acquire(path .. ".lock")
  if not release then
    return false
  end

  local records = batch.records
  local disk, status = read_records(path)
  local function fail(message)
    release()
    if not batch.warned then
      batch.warned = true
      vim.notify("koan: " .. message .. " " .. path, vim.log.levels.WARN)
    end
  end
  if not disk then
    return fail("could not read history:")
  end
  local ok, data = pcall(function()
    return vim.json.encode(merge(records, disk))
  end)
  if not ok then
    release()
    return
  end
  local fd, tmp = vim.uv.fs_mkstemp(path .. ".XXXXXX")
  if not fd then
    release()
    return
  end

  batch.writing = true
  local function finish(err, bytes)
    local closed = vim.uv.fs_close(fd)
    local ready = not err and bytes == #data and closed
    local backup
    if ready and status == "corrupt" then
      backup = tmp .. ".corrupt"
      if not vim.uv.fs_copyfile(path, backup, { excl = true }) then
        vim.uv.fs_unlink(tmp)
        batch.writing = false
        return fail("could not back up corrupt history:")
      end
    end
    local saved = ready and vim.uv.fs_rename(tmp, path)
    if not saved then
      vim.uv.fs_unlink(tmp)
    end
    release()
    batch.writing = false
    if saved then
      -- A newer save may have replaced an entry during the write.
      local committed = {}
      for _, record in ipairs(records) do
        committed[record] = true
      end
      batch.records = vim.tbl_filter(function(record)
        return not committed[record]
      end, batch.records)
      if #batch.records == 0 then
        pending[path] = nil
      end
      if backup then
        vim.notify("koan: backed up corrupt history to " .. backup, vim.log.levels.WARN)
      end
    end
  end
  if not vim.uv.fs_write(fd, data, 0, vim.schedule_wrap(finish)) then
    finish("write failed")
  end
end

function M.flush()
  if not vim.wait(2000, function()
    for path, batch in pairs(pending) do
      write(path, batch)
    end
    return next(pending) == nil
  end, 20) then
    vim.notify("koan: could not save history", vim.log.levels.WARN)
  end
end

vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("KoanHistory", { clear = true }),
  callback = M.flush,
})

function M.save(thread)
  if not thread or thread.read_only then
    return
  end

  local path = M.path()
  local batch = pending[path] or { records = {} }
  pending[path] = batch
  batch.records = merge({ serialize_thread(thread) }, batch.records)
  if not batch.scheduled then
    batch.scheduled = true
    local function attempt()
      batch.scheduled = false
      if pending[path] == batch and (batch.writing or write(path, batch) == false) then
        batch.scheduled = true
        vim.defer_fn(attempt, 100)
      end
    end
    vim.defer_fn(attempt, 100)
  end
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
