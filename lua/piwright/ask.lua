local chat = require("piwright.chat")
local config = require("piwright.config")
local history = require("piwright.history")
local sidebar = require("piwright.sidebar")

local M = {}

local SEL_NS = vim.api.nvim_create_namespace("piwright_ask_selection")
local FLOAT_NS = vim.api.nvim_create_namespace("piwright_ask_float")
local AUGROUP = vim.api.nvim_create_augroup("PiwrightAsk", { clear = true })

local state = nil

function M.place(win, s, e, height)
  local info = vim.fn.getwininfo(win)[1] or {}
  local topline = info.topline or 1
  local col = info.textoff or 0
  local win_height = info.height or vim.api.nvim_win_get_height(win)
  local border_h = config.options.border ~= "none" and 2 or 0

  local below_row = e - topline + 1
  if below_row >= 0 and (below_row + height + border_h) <= win_height then
    return { row = below_row, col = col }
  end

  local above_row = math.max(0, s - topline - height - 1)
  return { row = above_row, col = col }
end

local function clear_selection(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, SEL_NS, 0, -1)
  end
end

local function highlight_selection(buf, s, e)
  clear_selection(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  for lnum = s, e do
    vim.api.nvim_buf_set_extmark(buf, SEL_NS, lnum - 1, 0, {
      line_hl_group = "Visual",
    })
  end
end

local function close_float(save_history)
  if not state then
    return
  end
  local current = state
  state = nil

  clear_selection(current.code_buf)
  if save_history and current.thread and #(current.thread.turns or {}) > 0 then
    history.save(current.thread)
  end
  if current.win and vim.api.nvim_win_is_valid(current.win) then
    pcall(vim.api.nvim_win_close, current.win, true)
  end
end

local function float_width(code_win, col)
  local win_w = vim.api.nvim_win_get_width(code_win)
  return math.max(10, math.min(60, win_w - col))
end

local function float_title(sel)
  return string.format(" Ask about L%d–%d ", sel.start_line, sel.end_line)
end

function M.redraw(thread)
  if not state then
    return
  end
  if not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return
  end
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  if not state.code_win or not vim.api.nvim_win_is_valid(state.code_win) then
    return
  end

  local thr = thread or state.thread
  local tail = vim.fn.fnamemodify(thr.file or "", ":t")
  local all_lines, all_hls = sidebar.build_lines(thr, tail)

  local lines = {}
  for i = 4, #all_lines do
    lines[#lines + 1] = all_lines[i]
  end
  while #lines > 0 and lines[#lines] == "" do
    lines[#lines] = nil
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "› "

  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(state.buf, FLOAT_NS, 0, -1)

  for _, hl in ipairs(all_hls) do
    local row = hl.line - 3
    if row >= 0 and row < (#lines - 2) then
      local line_text = lines[row + 1] or ""
      local end_col = hl.col_end == -1 and #line_text or math.min(hl.col_end, #line_text)
      local start_col = math.min(hl.col_start or 0, end_col)
      vim.api.nvim_buf_set_extmark(state.buf, FLOAT_NS, row, start_col, {
        end_row = row,
        end_col = end_col,
        hl_group = hl.hl_group,
        hl_eol = hl.col_end == -1,
      })
    end
  end

  local sel = thr.selection
  local height = math.min(12, math.max(1, #lines))
  local pos = M.place(state.code_win, sel.start_line, sel.end_line, height)
  local width = float_width(state.code_win, pos.col)

  vim.api.nvim_win_set_config(state.win, {
    relative = "win",
    win = state.code_win,
    row = pos.row,
    col = pos.col,
    width = width,
    height = height,
    border = config.options.border,
    title = float_title(sel),
    title_pos = "left",
    footer = "n next hint · <C-o> move to sidebar · q close",
  })

  pcall(vim.api.nvim_win_set_cursor, state.win, { #lines, #"› " })
end

local function submit_prompt()
  if not state or not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  local count = vim.api.nvim_buf_line_count(state.buf)
  local last = vim.api.nvim_buf_get_lines(state.buf, count - 1, count, false)[1] or ""
  local text = vim.trim((last:gsub("^›%s*", "")))
  if text == "" then
    return
  end
  vim.cmd("stopinsert")
  chat.send(state.thread, text, M.redraw)
end

local function move_to_sidebar()
  if not state then
    return
  end
  local thread = state.thread
  vim.cmd("stopinsert")
  close_float(false)
  sidebar.open()
  sidebar.render(thread)
end

function M.open(to_sidebar)
  vim.cmd("normal! \27")

  local code_win = vim.api.nvim_get_current_win()
  local code_buf = vim.api.nvim_get_current_buf()
  local s = vim.api.nvim_buf_get_mark(code_buf, "<")[1]
  local e = vim.api.nvim_buf_get_mark(code_buf, ">")[1]
  if s == 0 or e == 0 then
    local row = vim.api.nvim_win_get_cursor(code_win)[1]
    s, e = row, row
  end
  if s > e then
    s, e = e, s
  end

  local sel_lines = vim.api.nvim_buf_get_lines(code_buf, s - 1, e, false)
  local selection = { start_line = s, end_line = e, lines = sel_lines }
  local thread = chat.new_thread(code_buf, {
    source = to_sidebar and "sidebar" or "float",
    mode = "ask",
    selection = selection,
  })

  if to_sidebar then
    sidebar.open()
    sidebar.render(thread)
    sidebar.focus_input(string.format("Ask about L%d–%d…", s, e))
    return
  end

  close_float(true)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "piwright"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "› " })

  local pos = M.place(code_win, s, e, 1)
  local width = float_width(code_win, pos.col)

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "win",
    win = code_win,
    row = pos.row,
    col = pos.col,
    width = width,
    height = 1,
    style = "minimal",
    border = config.options.border,
    title = float_title(selection),
    title_pos = "left",
    footer = "<CR> ask · <Esc> cancel · <C-o> move to sidebar",
  })

  vim.wo[win].winhighlight =
    "NormalFloat:PiwrightFloat,FloatTitle:PiwrightFloatTitle,FloatFooter:PiwrightMuted"
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true

  highlight_selection(code_buf, s, e)

  state = {
    win = win,
    buf = buf,
    code_win = code_win,
    code_buf = code_buf,
    thread = thread,
  }

  local map_opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set({ "n", "i" }, "<CR>", submit_prompt, map_opts)
  vim.keymap.set("n", "q", function()
    close_float(true)
  end, map_opts)
  vim.keymap.set("n", "<Esc>", function()
    close_float(true)
  end, map_opts)
  vim.keymap.set("n", "n", function()
    if state then
      chat.next(state.thread, M.redraw)
    end
  end, map_opts)
  vim.keymap.set("n", "r", function()
    if state then
      chat.retry(state.thread, M.redraw)
    end
  end, map_opts)
  vim.keymap.set("n", "<C-c>", function()
    if state then
      chat.stop(state.thread)
      M.redraw(state.thread)
    end
  end, map_opts)
  vim.keymap.set({ "n", "i" }, "<C-o>", move_to_sidebar, map_opts)

  vim.api.nvim_create_autocmd("WinClosed", {
    group = AUGROUP,
    pattern = tostring(win),
    once = true,
    callback = function()
      close_float(true)
    end,
  })

  pcall(vim.api.nvim_win_set_cursor, win, { 1, #"› " })
  vim.cmd("startinsert!")
end

return M
