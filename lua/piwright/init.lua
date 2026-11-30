local ask = require("piwright.ask")
local chat = require("piwright.chat")
local coach = require("piwright.coach")
local coach_float = require("piwright.coach_float")
local config = require("piwright.config")
local highlights = require("piwright.highlights")
local history = require("piwright.history")
local picker = require("piwright.picker")
local review = require("piwright.review")
local sidebar = require("piwright.sidebar")
local status = require("piwright.status")
local subq = require("piwright.subq")

local M = {}

M.status = status.get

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

local function thread_from_record(record)
  local buf = current_code_buf()
  local selection = nil
  if record.selection then
    local sel_lines = record.selection.lines
    if not sel_lines and vim.api.nvim_buf_is_valid(buf) then
      local count = vim.api.nvim_buf_line_count(buf)
      local s = math.max(1, math.min(count, record.selection.start_line or 1))
      local e = math.max(s, math.min(count, record.selection.end_line or s))
      sel_lines = vim.api.nvim_buf_get_lines(buf, s - 1, e, false)
    end
    selection = {
      start_line = record.selection.start_line,
      end_line = record.selection.end_line,
      lines = sel_lines or {},
    }
  end

  local thread = chat.new_thread(buf, {
    source = record.source or "sidebar",
    mode = record.mode or "ask",
    selection = selection,
  })
  if record.id then
    thread.id = record.id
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
    vim.notify("piwright: no coach comment on this line", vim.log.levels.INFO)
    return
  end
  fn(item)
end

local function dispatch(sub, cmd)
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
    if chat.current then
      chat.next(chat.current, sidebar.render)
    else
      vim.notify("piwright: nothing to step through yet", vim.log.levels.INFO)
    end
  elseif sub == "back" then
    if chat.current then
      chat.back(chat.current, sidebar.render)
    else
      vim.notify("piwright: nothing to step through yet", vim.log.levels.INFO)
    end
  elseif sub == "review" then
    review.run(current_code_buf())
  elseif sub == "example" then
    local thread = chat.current
      or chat.new_thread(current_code_buf(), { source = "sidebar", mode = "ask" })
    sidebar.open()
    sidebar.render(thread)
    chat.example(thread, sidebar.render)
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
    if chat.current then
      chat.stop(chat.current)
      sidebar.render(chat.current)
    end
  elseif sub == "retry" then
    if chat.current then
      chat.retry(chat.current, sidebar.render)
    end
  else
    vim.notify("piwright: unknown command: " .. sub, vim.log.levels.WARN)
  end
end

local function setup_keymaps()
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { silent = true, desc = desc })
  end

  map("n", "<leader>pp", function()
    dispatch("toggle")
  end, "Piwright: toggle sidebar")
  map("n", "<leader>ph", function()
    dispatch("pick")
  end, "Piwright: pick help")
  map("n", "<leader>pn", function()
    dispatch("next")
  end, "Piwright: next hint or step")
  map("n", "<leader>pb", function()
    dispatch("back")
  end, "Piwright: previous hint or step")
  map("n", "<leader>pr", function()
    dispatch("review")
  end, "Piwright: review file")
  map("n", "<leader>pe", function()
    dispatch("example")
  end, "Piwright: docs example")
  map("n", "<leader>ps", function()
    dispatch("solved")
  end, "Piwright: mark coach note solved")
  map("n", "<leader>pd", function()
    dispatch("dismiss")
  end, "Piwright: dismiss coach note")
  map("n", "<leader>pw", function()
    dispatch("why")
  end, "Piwright: explain coach note")

  map(
    "x",
    "<leader>pa",
    ":<C-u>lua require('piwright.ask').open(false)<CR>",
    "Piwright: ask about selection"
  )
  map(
    "x",
    "<leader>pA",
    ":<C-u>lua require('piwright.ask').open(true)<CR>",
    "Piwright: ask about selection in sidebar"
  )
end

function M.setup(opts)
  config.setup(opts)
  highlights.setup()

  vim.api.nvim_create_user_command("Piwright", function(cmd)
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

  if config.options.keymaps then
    setup_keymaps()
  end

  local group = vim.api.nvim_create_augroup("piwright", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufReadPost" }, {
    group = group,
    callback = function(args)
      coach.attach(args.buf)
    end,
  })
  coach.attach(vim.api.nvim_get_current_buf())

  if config.options.check_on_startup ~= false then
    subq.check_models(function(ok, msg)
      if not ok then
        vim.notify("piwright: " .. msg, vim.log.levels.ERROR)
      end
    end)
  end
end

return M
