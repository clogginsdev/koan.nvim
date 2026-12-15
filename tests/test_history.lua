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
    h.eq(loaded[1].selection, { start_line = 5, end_line = 8 })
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

return T
