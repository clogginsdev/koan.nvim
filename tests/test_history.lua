local h = require("helpers")
local history = require("koan.history")

local T = {}

local function with_temp_path(body)
  local orig = history.path
  local tmp = vim.fn.tempname()
  history.path = function()
    return tmp
  end

  local ok, err = pcall(body, tmp)
  history.flush()
  history.path = orig
  pcall(os.remove, tmp)

  if not ok then
    error(err)
  end
end

function T.load_returns_empty_when_missing_or_bad_json()
  with_temp_path(function(tmp)
    h.eq(history.load(), {})

    vim.fn.writefile({ "{not valid json" }, tmp, "b")
    h.eq(history.load(), {})
  end)
end

function T.corrupt_history_is_backed_up_before_new_threads_are_saved()
  with_temp_path(function(tmp)
    for id, broken in ipairs({ "{not valid json", '{"wrong":"shape"}' }) do
      vim.fn.writefile({ broken }, tmp, "b")
      history.save({ id = id })
      history.flush()
      h.eq(vim.json.decode(vim.fn.readfile(tmp)[1])[1].id, id)
      local backups = vim.fn.glob(tmp .. ".*.corrupt", false, true)
      h.eq(#backups, id)
      h.ok(vim.tbl_contains(vim.tbl_map(function(path) return vim.fn.readfile(path)[1] end, backups), broken))
    end
    for _, path in ipairs(vim.fn.glob(tmp .. ".*.corrupt", false, true)) do
      os.remove(path)
    end
  end)
end

function T.unreadable_history_is_not_treated_as_corruption()
  with_temp_path(function(tmp)
    vim.fn.mkdir(tmp)
    local notify, warning = vim.notify
    vim.notify = function(message) warning = message end
    history.save({ id = 42 })
    local warned = vim.wait(1000, function() return warning ~= nil end)
    vim.notify = notify
    h.eq(vim.fn.delete(tmp, "d"), 0)
    history.flush()
    h.ok(warned and warning:find("could not read history", 1, true))
    h.eq(vim.json.decode(vim.fn.readfile(tmp)[1])[1].id, 42)
  end)
end

function T.save_and_load_roundtrip()
  with_temp_path(function()
    local thread = {
      id = 10,
      file = "/tmp/example.lua",
      source = "float",
      created = 1700000000,
      selection = { start_line = 5, end_line = 8, lines = { "local a = 1" } },
      mode = "ask",
      turns = {
        { role = "user", content = "Why?", time = 1700000001 },
        { role = "assistant", content = "Look at line 6.", kind = "coach", time = 1700000002 },
      },
    }

    history.save(thread)
    local loaded = history.load()
    h.eq(#loaded, 1)
    h.eq(loaded[1].id, 10)
    h.eq(loaded[1].file, "/tmp/example.lua")
    h.eq(loaded[1].source, "float")
    h.eq(loaded[1].created, 1700000000)
    h.eq(loaded[1].selection, { start_line = 5, end_line = 8, digest = vim.fn.sha256("local a = 1") })
    h.eq(loaded[1].mode, "ask")
    h.eq(loaded[1].turns, {
      { role = "user", content = "Why?" },
      { role = "assistant", content = "Look at line 6.", kind = "coach" },
    })
  end)
end

function T.save_upserts_by_id()
  with_temp_path(function()
    history.save({
      id = 1,
      file = "a.lua",
      source = "sidebar",
      created = 100,
      mode = "ask",
      turns = { { role = "user", content = "first" } },
    })
    history.save({
      id = 2,
      file = "b.lua",
      source = "sidebar",
      created = 200,
      mode = "stuck",
      turns = { { role = "user", content = "second" } },
    })
    history.save({
      id = 1,
      file = "a.lua",
      source = "sidebar",
      created = 100,
      mode = "ask",
      turns = {
        { role = "user", content = "first" },
        { role = "assistant", content = "updated reply" },
      },
    })

    local loaded = history.load()
    h.eq(#loaded, 2)
    h.eq(loaded[1].id, 1)
    h.eq(#loaded[1].turns, 2)
    h.eq(loaded[1].turns[2].content, "updated reply")
    h.eq(loaded[2].id, 2)
  end)
end

function T.save_flushes_to_disk_and_keeps_cache_consistent()
  with_temp_path(function(tmp)
    history.save({
      id = 7,
      file = "c.lua",
      source = "sidebar",
      created = 300,
      mode = "ask",
      turns = { { role = "user", content = "persist me" } },
    })

    h.eq(vim.fn.filereadable(tmp), 0, "save should not block on disk writes")
    h.eq(history.load()[1].id, 7, "cache should serve reads before the write lands")

    history.flush()
    local decoded = vim.json.decode(table.concat(vim.fn.readfile(tmp), "\n"))
    h.eq(decoded[1].id, 7)
    h.eq(decoded[1].turns[1].content, "persist me")
  end)
end

function T.abandoned_lock_does_not_block_the_next_writer()
  with_temp_path(function(tmp)
    local child = vim.system({ vim.v.progpath, "--version" })
    vim.fn.mkdir(tmp .. ".lock/" .. child.pid, "p")
    h.eq(child:wait(5000).code, 0)
    history.save({ id = 42 })
    history.flush()
    h.eq(vim.json.decode(vim.fn.readfile(tmp)[1])[1].id, 42)
    h.eq(vim.fn.isdirectory(tmp .. ".lock"), 0)
  end)
end

function T.independent_writers_merge_and_clean_flush_does_not_overwrite()
  with_temp_path(function(tmp)
    local function writer()
      return vim.system({ vim.v.progpath, "--headless", "-u", "NONE", "-i", "NONE",
        "-c", "lua " .. string.format([[
          package.path = %q
          local history = require("koan.history")
          history.path = function() return %q end
          history.save(require("koan.chat").new_thread(0))
        ]], package.path, tmp),
        "-c", "qa!",
      })
    end
    history.save({ id = 1 })
    h.ok(vim.wait(1000, function() return vim.fn.filereadable(tmp) == 1 end))
    local a, b = writer(), writer()
    h.eq(a:wait(5000).code, 0)
    h.eq(b:wait(5000).code, 0)
    history.flush()
    local disk = vim.json.decode(vim.fn.readfile(tmp)[1])
    h.eq(#disk, 3)
    h.ok(disk[1].id ~= disk[2].id)
    h.eq(disk[3].id, 1)
  end)
end

function T.restore_resolves_the_original_file_or_stays_read_only()
  with_temp_path(function()
    local chat = require("koan.chat")
    local sidebar = require("koan.sidebar")
    require("koan").setup({ check_on_startup = false, keymaps = false })
    local path = vim.fn.tempname()
    vim.fn.writefile({ "from A" }, path)
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.api.nvim_buf_set_lines(b, 0, -1, false, { "from B" })
    history.save({ id = 23, file = path, selection = { start_line = 1, end_line = 1, lines = { "from A" } } })
    local select = vim.ui.select
    vim.ui.select = function(items, _, cb) cb(items[1]) end
    local ok, err = pcall(function()
      vim.cmd("Koan history")
      local thread = chat.current
      h.eq(thread.id, 23)
      h.eq(thread.selection.lines, { "from A" })
      h.eq(chat.file_context(thread), "File: " .. path .. "\nfrom A")
      vim.api.nvim_buf_set_name(thread.bufnr, path .. ".renamed")
      h.ok(not chat.can_send(thread))
      vim.api.nvim_buf_set_name(thread.bufnr, path)
      h.ok(chat.can_send(thread))
      vim.api.nvim_buf_set_lines(thread.bufnr, 0, -1, false, { "changed" })
      h.ok(not chat.can_send(thread))
      vim.cmd("Koan history")
      h.ok(chat.current.read_only)
      chat.send(chat.current, "why?")
      h.eq(#chat.current.turns, 0)
      vim.api.nvim_buf_delete(thread.bufnr, { force = true })
      os.remove(path)
      vim.cmd("Koan history")
      h.ok(chat.current.read_only)
    end)
    vim.ui.select = select
    sidebar.close()
    chat.current = nil
    vim.api.nvim_buf_delete(b, { force = true })
    require("koan.config").setup()
    assert(ok, err)
  end)
end

return T
