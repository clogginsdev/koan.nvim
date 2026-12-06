local h = require("helpers")
local chat = require("koan.chat")
local coach_float = require("koan.coach_float")
local history = require("koan.history")
local koan = require("koan")
local sidebar = require("koan.sidebar")
local provider = require("koan.provider")
local search = require("koan.search")

local T = {}

function T.setup_commands_toggle_and_keymaps()
  local orig_stream = provider.stream
  local orig_complete = provider.complete
  local orig_decide = provider.decide
  local orig_check_models = provider.check_models
  local orig_lookup = search.lookup
  local orig_notify = vim.notify
  local orig_select = vim.ui.select
  local orig_history_path = history.path
  local tmp_history = vim.fn.tempname()

  history.path = function()
    return tmp_history
  end
  vim.ui.select = function(_, _, on_choice)
    if on_choice then
      on_choice(nil)
    end
  end

  provider.stream = function(_, handlers)
    if handlers and handlers.on_done then
      handlers.on_done("What do you expect here?")
    end
    return { stop = function() end }
  end
  provider.complete = function(_, _, cb)
    cb(nil, '{"intro":"ok","notes":[],"good":"clean"}')
  end
  provider.decide = function(_, _, _, _, cb)
    cb(nil, 0.0)
  end
  provider.check_models = function(cb)
    cb(true, "subq-savant-1.4 is available")
  end
  search.lookup = function(opts, cb)
    cb(opts.url and { url = opts.url, title = opts.title } or nil)
  end
  vim.notify = function() end

  local ok, err = pcall(function()
    vim.cmd.edit(vim.fn.tempname() .. ".lua")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local a = 1", "return a" })

    koan.setup({ check_on_startup = false })

    local before = #vim.api.nvim_list_wins()
    vim.cmd("Koan toggle")
    local opened = #vim.api.nvim_list_wins()
    h.ok(opened > before, "toggle should open sidebar windows")

    vim.cmd("Koan toggle")
    local closed = #vim.api.nvim_list_wins()
    h.eq(closed, before, "second toggle should close sidebar windows")

    local code_win = vim.api.nvim_get_current_win()
    local subcommands = {
      "next", "back", "why", "solved", "dismiss", "stop", "retry", "history",
      "pick", "review", "example", "1,2Koan ask_sidebar", "1,2Koan ask",
    }
    for _, sub in ipairs(subcommands) do
      vim.api.nvim_set_current_win(code_win)
      vim.cmd("stopinsert")
      local cmd = sub:find("Koan", 1, true) and sub or ("Koan " .. sub)
      local cmd_ok, cmd_err = pcall(vim.cmd, cmd)
      h.ok(cmd_ok, cmd .. " failed: " .. tostring(cmd_err))
    end
    vim.cmd("stopinsert")
    require("koan.ask").open(false)

    local normal_keys = {
      "<leader>pp",
      "<leader>ph",
      "<leader>pn",
      "<leader>pb",
      "<leader>pr",
      "<leader>pe",
      "<leader>ps",
      "<leader>pd",
      "<leader>pw",
    }
    for _, lhs in ipairs(normal_keys) do
      local mapped = vim.fn.maparg(lhs, "n", false, true)
      h.ok(type(mapped) == "table" and next(mapped) ~= nil, "missing normal keymap " .. lhs)
    end

    for _, lhs in ipairs({ "<leader>pa", "<leader>pA" }) do
      local mapped = vim.fn.maparg(lhs, "x", false, true)
      h.ok(type(mapped) == "table" and next(mapped) ~= nil, "missing visual keymap " .. lhs)
    end

    h.eq(type(koan.status()), "string")
  end)

  coach_float.close()
  sidebar.close()
  chat.current = nil
  provider.stream = orig_stream
  provider.complete = orig_complete
  provider.decide = orig_decide
  provider.check_models = orig_check_models
  search.lookup = orig_lookup
  vim.notify = orig_notify
  vim.ui.select = orig_select
  history.path = orig_history_path
  pcall(os.remove, tmp_history)

  if not ok then
    error(err)
  end
end

function T.coach_flow_on_save()
  local config = require("koan.config")
  local coach = require("koan.coach")
  local orig_complete = provider.complete
  local orig_decide = provider.decide
  local orig_lookup = search.lookup
  local orig_notify = vim.notify
  local solved = false

  provider.complete = function(_, opts, cb)
    local name = opts.response_format.json_schema.name
    if name == "koan_coach" then
      local issues = {}
      for line = 1, 5 do
        issues[#issues + 1] = {
          line = line, short = "Something seems off here.", explanation = "What does this return?",
          docs_source = "Lua manual", docs_quote = "quote", docs_url = "https://www.lua.org/manual/5.1/",
        }
      end
      cb(nil, vim.json.encode({ issues = issues }))
    else
      cb(nil, vim.json.encode({ solved = solved, still_off = "same check", expected = "a different branch" }))
    end
  end
  provider.decide = function(_, _, _, _, cb)
    cb(nil, 0.0)
  end
  search.lookup = function(opts, cb)
    cb(opts.url and { url = opts.url, title = opts.title } or nil)
  end
  vim.notify = function() end

  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false })
    config.options.review.every_nth_save = 2
    local path = vim.fn.tempname() .. ".lua"
    vim.cmd.edit(path)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local a = 1", "local b = 2", "local c = 3", "local d = 4", "local e = 5" })
    local buf = vim.api.nvim_get_current_buf()
    coach.attach(buf)

    vim.cmd("silent write")
    h.eq(#(coach.buffers[buf] and coach.buffers[buf].items or {}), 0, "first save should not scan")
    vim.cmd("silent write")
    h.eq(#coach.buffers[buf].items, 5, "second save scans")

    local with_text = 0
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, coach.NS, 0, -1, { details = true })) do
      if mark[4].virt_text then
        with_text = with_text + 1
      end
    end
    h.eq(with_text, 3, "only 3 ghost comments visible")
    h.eq(#vim.fn.getqflist(), 5, "all 5 in quickfix")

    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd("Koan dismiss")
    h.eq(#coach.buffers[buf].items, 4)
    vim.cmd("silent write")
    vim.cmd("silent write")
    h.eq(#coach.buffers[buf].items, 4, "dismissed issue is not flagged again")

    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd("Koan why")
    require("koan.coach_float").close()
    vim.cmd("Koan solved")
    require("koan.coach_float").close()
    h.eq(coach.item_at_cursor().status, "still_off")

    solved = true
    vim.cmd("Koan solved")
    vim.wait(1700, function()
      return #coach.buffers[buf].items == 3
    end)
    h.eq(#coach.buffers[buf].items, 3, "solved comment fades out and is removed")

    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { "local c = 30" })
    coach.on_change(buf)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    h.eq(coach.item_at_cursor().status, "stale")
    h.ok(coach.summary(buf):find("L3 stale", 1, true), "summary mentions stale line")
  end)

  provider.complete = orig_complete
  provider.decide = orig_decide
  search.lookup = orig_lookup
  vim.notify = orig_notify
  if not ok then
    error(err)
  end
end

return T
