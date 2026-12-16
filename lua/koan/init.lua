local ask = require("koan.ask")
local chat = require("koan.chat")
local coach = require("koan.coach")
local coach_float = require("koan.coach_float")
local config = require("koan.config")
local highlights = require("koan.highlights")
local history = require("koan.history")
local picker = require("koan.picker")
local review = require("koan.review")
local sidebar = require("koan.sidebar")
local status = require("koan.status")
local provider = require("koan.provider")

local M = {}

M.status = status.get
M.keymap_conflicts = {}

local SUBCOMMANDS = {
  "toggle",
  "pick",
  "ask",
  "ask_sidebar",
  "next",
  "back",
  "review",
  "example",
  "solved",
  "dismiss",
  "why",
  "history",
  "stop",
  "retry",
}

local function current_code_buf()
  local win = sidebar.code_win()
  if win and vim.api.nvim_win_is_valid(win) then
    return vim.api.nvim_win_get_buf(win)
  end
  return vim.api.nvim_get_current_buf()
end

local function saved_source(record)
  local path = record.file
  if not path or path == "" or path ~= vim.fn.fnamemodify(path, ":p") then
    return
  end
  local buf = vim.fn.bufnr(path)
  if buf == -1 or not vim.api.nvim_buf_is_loaded(buf) then
    if vim.fn.filereadable(path) == 0 then
      return
    end
    buf = vim.fn.bufadd(path)
    if buf <= 0 or not pcall(vim.fn.bufload, buf) or not vim.api.nvim_buf_is_loaded(buf) then
      return
    end
  end
  if vim.api.nvim_buf_get_name(buf) ~= path then
    return
  end
  local sel = record.selection
  if not sel then
    return buf
  end
  local first, last = sel.start_line, sel.end_line
  if not first or not last or first < 1 or last < first or last > vim.api.nvim_buf_line_count(buf) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, true)
  local digest = sel.digest or (sel.lines and vim.fn.sha256(table.concat(sel.lines, "\n")))
  if digest == vim.fn.sha256(table.concat(lines, "\n")) then
    return buf, { start_line = first, end_line = last, lines = lines }
  end
end

local function thread_from_record(record)
  local buf, selection = saved_source(record)
  local thread = chat.new_thread(buf, {
    id = record.id,
    source = record.source or "sidebar",
    mode = record.mode or "ask",
    selection = selection,
  })
  thread.restored = true
  if not buf then
    thread.read_only = true
    thread.status = "error"
    thread.error = "Read-only history: reopen the original file or reselect the lines."
  elseif selection then
    thread.selection_tick = vim.api.nvim_buf_get_changedtick(buf)
  end
  if record.file and record.file ~= "" then
    thread.file = record.file
  end
  if record.created then
    thread.created = record.created
  end
  thread.turns = vim.deepcopy(record.turns or {})
  return thread
end

local function run_coach_action(fn)
  local item = coach.item_at_cursor()
  if not item then
    vim.notify("koan: no coach comment on this line", vim.log.levels.INFO)
    return
  end
  fn(item)
end

local startup_checked = false

-- The provider check hits the network, so it waits until Koan is first used
-- instead of running on every Neovim start.
local function maybe_check_models()
  if startup_checked or config.options.check_on_startup == false then
    return
  end
  startup_checked = true
  provider.check_models(function(ok, msg, level)
    if not ok then
      local lvl = level == "warn" and vim.log.levels.WARN or vim.log.levels.ERROR
      vim.notify("koan: " .. msg, lvl)
    end
  end)
end

local function active_thread()
  local ask_thread = ask.current and ask.current() or nil
  if ask_thread then
    return ask_thread, ask.refresh
  end
  if chat.current then
    return chat.current, sidebar.refresh
  end
  return nil, nil
end

local function dispatch(sub, cmd)
  maybe_check_models()
  sub = (sub and sub ~= "") and sub or "toggle"

  if sub == "toggle" then
    sidebar.toggle()
  elseif sub == "pick" then
    picker.open()
  elseif sub == "ask" or sub == "ask_sidebar" then
    if cmd and cmd.range == 2 then
      local buf = vim.api.nvim_get_current_buf()
      pcall(vim.api.nvim_buf_set_mark, buf, "<", cmd.line1, 0, {})
      pcall(vim.api.nvim_buf_set_mark, buf, ">", cmd.line2, 0, {})
    end
    ask.open(sub == "ask_sidebar")
  elseif sub == "next" then
    local thread, render = active_thread()
    if thread then
      chat.next(thread, render)
    else
      vim.notify("koan: nothing to step through yet", vim.log.levels.INFO)
    end
  elseif sub == "back" then
    local thread, render = active_thread()
    if thread then
      chat.back(thread, render)
    else
      vim.notify("koan: nothing to step through yet", vim.log.levels.INFO)
    end
  elseif sub == "review" then
    review.run(current_code_buf())
  elseif sub == "example" then
    local thread = chat.current
      or chat.new_thread(current_code_buf(), { source = "sidebar", mode = "ask" })
    sidebar.open()
    sidebar.render(thread)
    chat.example(thread, sidebar.refresh)
  elseif sub == "solved" then
    run_coach_action(coach.solve)
  elseif sub == "dismiss" then
    run_coach_action(coach.dismiss)
  elseif sub == "why" then
    run_coach_action(coach_float.open)
  elseif sub == "history" then
    history.pick(function(record)
      local thread = thread_from_record(record)
      sidebar.open()
      sidebar.render(thread)
    end)
  elseif sub == "stop" then
    local thread, render = active_thread()
    if thread then
      chat.stop(thread)
      render(thread)
    end
  elseif sub == "retry" then
    local thread, render = active_thread()
    if thread then
      chat.retry(thread, render)
    end
  else
    vim.notify("koan: unknown command: " .. sub, vim.log.levels.WARN)
  end
end

local KEYMAP_SPECS = {
  {
    key = "toggle",
    mode = "n",
    desc = "Koan: toggle sidebar",
    rhs = function()
      dispatch("toggle")
    end,
  },
  {
    key = "pick",
    mode = "n",
    desc = "Koan: pick help",
    rhs = function()
      dispatch("pick")
    end,
  },
  {
    key = "next",
    mode = "n",
    desc = "Koan: next hint or step",
    rhs = function()
      dispatch("next")
    end,
  },
  {
    key = "back",
    mode = "n",
    desc = "Koan: previous hint or step",
    rhs = function()
      dispatch("back")
    end,
  },
  {
    key = "review",
    mode = "n",
    desc = "Koan: review file",
    rhs = function()
      dispatch("review")
    end,
  },
  {
    key = "example",
    mode = "n",
    desc = "Koan: docs example",
    rhs = function()
      dispatch("example")
    end,
  },
  {
    key = "solved",
    mode = "n",
    desc = "Koan: mark coach note solved",
    rhs = function()
      dispatch("solved")
    end,
  },
  {
    key = "dismiss",
    mode = "n",
    desc = "Koan: dismiss coach note",
    rhs = function()
      dispatch("dismiss")
    end,
  },
  {
    key = "why",
    mode = "n",
    desc = "Koan: explain coach note",
    rhs = function()
      dispatch("why")
    end,
  },
  {
    key = "ask",
    mode = "x",
    desc = "Koan: ask about selection",
    rhs = ":<C-u>lua require('koan.ask').open(false)<CR>",
  },
  {
    key = "ask_sidebar",
    mode = "x",
    desc = "Koan: ask about selection in sidebar",
    rhs = ":<C-u>lua require('koan.ask').open(true)<CR>",
  },
}

local applied_keymaps = {}

local function is_own_map(existing, entry)
  if type(existing) ~= "table" or next(existing) == nil then
    return false
  end
  if (existing.buffer or 0) ~= 0 then
    return false
  end
  if type(entry.rhs) == "function" then
    return existing.callback == entry.rhs
  end
  return existing.rhs == entry.rhs
end

local function clear_keymaps()
  for _, entry in ipairs(applied_keymaps) do
    local existing = vim.fn.maparg(entry.lhs, entry.mode, false, true)
    if is_own_map(existing, entry) then
      pcall(vim.keymap.del, entry.mode, entry.lhs)
    end
  end
  applied_keymaps = {}
end

local function setup_keymaps()
  clear_keymaps()
  M.keymap_conflicts = {}

  local km = config.options.keymaps
  if km == true then
    km = config.defaults.keymaps
  end
  if type(km) ~= "table" then
    return
  end

  local prefix = km.prefix
  if type(prefix) ~= "string" or prefix == "" then
    return
  end

  for _, spec in ipairs(KEYMAP_SPECS) do
    local suffix = km[spec.key]
    if type(suffix) == "string" and suffix ~= "" then
      local lhs = prefix .. suffix
      local existing = vim.fn.maparg(lhs, spec.mode, false, true)
      if type(existing) == "table" and next(existing) ~= nil and (existing.buffer or 0) == 0 then
        M.keymap_conflicts[#M.keymap_conflicts + 1] = {
          lhs = lhs,
          mode = spec.mode,
          desc = existing.desc,
          rhs = existing.rhs,
        }
      end
      vim.keymap.set(spec.mode, lhs, spec.rhs, { silent = true, desc = spec.desc })
      applied_keymaps[#applied_keymaps + 1] = {
        mode = spec.mode,
        lhs = lhs,
        rhs = spec.rhs,
      }
    end
  end
end

function M.setup(opts)
  startup_checked = false
  config.setup(opts)
  highlights.setup()

  vim.api.nvim_create_user_command("Koan", function(cmd)
    dispatch(vim.trim(cmd.args or ""), cmd)
  end, {
    nargs = "?",
    range = true,
    complete = function(arglead)
      return vim.tbl_filter(function(name)
        return vim.startswith(name, arglead)
      end, SUBCOMMANDS)
    end,
  })

  setup_keymaps()

  local group = vim.api.nvim_create_augroup("koan", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufReadPost" }, {
    group = group,
    callback = function(args)
      coach.attach(args.buf)
    end,
  })
  coach.attach(vim.api.nvim_get_current_buf())
end

return M
