local chat = require("koan.chat")
local config = require("koan.config")
local hints = require("koan.hints")
local history = require("koan.history")
local layout = require("koan.layout")
local loader = require("koan.loader")
local sidebar = require("koan.sidebar")

local M = {}

local SEL_NS = vim.api.nvim_create_namespace("koan_ask_selection")
local FLOAT_NS = vim.api.nvim_create_namespace("koan_ask_float")
local PLACEHOLDER_NS = vim.api.nvim_create_namespace("koan_ask_placeholder")
local AUGROUP = vim.api.nvim_create_augroup("KoanAsk", { clear = true })

local MAX_HEIGHT = 24

local INPUT_FOOTER = {
  { "<CR>", "KoanText" },
  { " ask · ", "KoanMuted" },
  { "<Esc>", "KoanText" },
  { " cancel · ", "KoanMuted" },
  { "<C-o>", "KoanText" },
  { " move to sidebar", "KoanMuted" },
}

local ANSWER_FOOTER = {
  { "n", "KoanText" },
  { " next hint · ", "KoanMuted" },
  { "<C-o>", "KoanText" },
  { " move to sidebar · ", "KoanMuted" },
  { "q", "KoanText" },
  { " close", "KoanMuted" },
}

local state = nil
local loader_tick = 1
local loader_timer = nil

local function stop_loader_timer()
  if loader_timer then
    pcall(loader_timer.stop, loader_timer)
    pcall(loader_timer.close, loader_timer)
    loader_timer = nil
  end
end

M.place = layout.place
M.MAX_HEIGHT = MAX_HEIGHT

local function parts_text(parts)
  local out = {}
  for i, part in ipairs(parts) do
    out[i] = part[1]
  end
  return table.concat(out)
end

local function make_parts_row(parts)
  local text = ""
  local hls = {}
  for _, part in ipairs(parts) do
    local start_col = #text
    text = text .. part[1]
    if part[2] then
      hls[#hls + 1] = { hl_group = part[2], col_start = start_col, col_end = #text }
    end
  end
  return { text = text, hls = hls }
end

local function make_line_row(text, group)
  local hls = {}
  if group then
    hls[1] = { hl_group = group, col_start = 0, col_end = #text }
  end
  return { text = text, hls = hls }
end

local function has_visible_turns(thread)
  for _, turn in ipairs((thread and thread.turns) or {}) do
    if not turn.hidden then
      return true
    end
  end
  return false
end

local function is_input_state(thread)
  return not has_visible_turns(thread)
    and (not thread or thread.status == nil or thread.status == "idle")
end

local function title_text(sel)
  return string.format("Ask about L%d–%d", sel.start_line, sel.end_line)
end

function M.current()
  if not state or not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return nil
  end
  return state.thread
end

function M.active()
  if not state or not state.win or not vim.api.nvim_win_is_valid(state.win) then
    return nil
  end
  local sel = state.thread and state.thread.selection
  if not sel then
    return nil
  end
  local status = state.thread.status
  return {
    start_line = sel.start_line,
    end_line = sel.end_line,
    busy = status == "thinking" or status == "streaming",
  }
end

local function strip_fences(text)
  local out = {}
  for _, line in ipairs(vim.split(text or "", "\n", { plain = true })) do
    if not line:match("^%s*```+[^`]*$") then
      out[#out + 1] = line
    end
  end
  return table.concat(out, "\n")
end

function M.build_lines(thread, width, max_height, scroll)
  width = type(width) == "number" and width or 60
  local cap = math.max(1, math.min(MAX_HEIGHT, type(max_height) == "number" and max_height or MAX_HEIGHT))
  local sel = (thread and thread.selection) or { start_line = 1, end_line = 1 }
  local borderless = config.options.border == "none"
  local title = title_text(sel)
  local input_only = is_input_state(thread)

  local top = {}
  if borderless then
    local subtitle = input_only and "koan" or "only these lines"
    local trow = layout.title_row(title, subtitle, width)
    top[1] = {
      text = trow,
      hls = { { hl_group = "KoanFloatTitle", col_start = 0, col_end = -1 } },
    }
    top[2] = { text = "", hls = {} }
  end

  local body = {}
  local bottom = {}
  local last_user_row = nil

  if input_only then
    bottom[#bottom + 1] = {
      text = "› ",
      is_input = true,
      hls = { { hl_group = "KoanMuted", col_start = 0, col_end = #"›" } },
    }
    if borderless then
      bottom[#bottom + 1] = { text = "", hls = {} }
      bottom[#bottom + 1] = make_parts_row(INPUT_FOOTER)
    end
  else
    local turns = (thread and thread.turns) or {}
    for _, turn in ipairs(turns) do
      if not turn.hidden then
        if turn.role == "user" then
          local wrapped = layout.wrap(turn.content or "", math.max(10, width - 5))
          if #wrapped == 0 then
            wrapped = { "" }
          end
          for idx, qline in ipairs(wrapped) do
            if idx == 1 then
              body[#body + 1] = make_parts_row({
                { "you", "KoanMuted" },
                { "  " .. qline, "KoanText" },
              })
              last_user_row = #body
            else
              body[#body + 1] = make_line_row("     " .. qline, "KoanText")
            end
          end
          body[#body + 1] = { text = "", hls = {} }
        else
          local group = turn.kind == "error" and "KoanError"
            or (turn.kind == "note" and "KoanMuted" or "KoanText")
          local content = strip_fences(turn.content or "")
          for _, tline in ipairs(layout.wrap(content, width)) do
            body[#body + 1] = make_line_row(tline, group)
          end
          body[#body + 1] = { text = "", hls = {} }
        end
      end
    end

    if thread then
      if thread.status == "thinking" or thread.status == "streaming" then
        for i, parts in ipairs(loader.parts(thread.status, loader_tick)) do
          local row = make_parts_row(parts)
          row.frame_row = i
          body[#body + 1] = row
        end
        body[#body + 1] = { text = "", hls = {} }
      elseif thread.status == "offline" then
        local msg = "✕ Can't reach " .. (config.options.model_name or "SubQ Savant")
        body[#body + 1] = make_line_row(msg, "KoanError")
        body[#body + 1] = { text = "", hls = {} }
      elseif thread.status == "error" then
        body[#body + 1] = make_line_row("✕ " .. (thread.error or "Request failed"), "KoanError")
        body[#body + 1] = { text = "", hls = {} }
      elseif thread.status == "stopped" then
        local last = turns[#turns]
        if not (last and last.kind == "note" and last.content == "stopped") then
          body[#body + 1] = make_line_row("stopped", "KoanMuted")
          body[#body + 1] = { text = "", hls = {} }
        end
      end
    end

    local level = (thread and thread.hints and thread.hints.level) or 1
    bottom[#bottom + 1] = make_parts_row({
      { hints.label(level), "KoanHint" },
      { "  " .. (hints.NAMES[level] or ""), "KoanMuted" },
    })
    bottom[#bottom + 1] = {
      text = "› ",
      is_input = true,
      hls = { { hl_group = "KoanMuted", col_start = 0, col_end = #"›" } },
    }
    if borderless then
      bottom[#bottom + 1] = { text = "", hls = {} }
      bottom[#bottom + 1] = make_parts_row(ANSWER_FOOTER)
    end
  end

  if #top + #bottom > cap and #top > 1 and top[#top].text == "" then
    table.remove(top)
  end
  if #top + #bottom > cap then
    for i = #bottom, 1, -1 do
      if bottom[i].text == "" and not bottom[i].is_input then
        table.remove(bottom, i)
        if #top + #bottom <= cap then
          break
        end
      end
    end
  end
  if #top + #bottom > cap then
    for i = #bottom, 1, -1 do
      if not bottom[i].is_input then
        table.remove(bottom, i)
        if #top + #bottom <= cap then
          break
        end
      end
    end
  end
  while #top > 0 and #top + #bottom > cap do
    table.remove(top)
  end

  local max_body = math.max(0, cap - #top - #bottom)
  local body_total = #body
  local tail_start = 1
  if body_total > max_body then
    if last_user_row and (body_total - last_user_row + 1) <= max_body then
      tail_start = last_user_row
    else
      tail_start = body_total - max_body + 1
    end
    while #top > 0 and body[tail_start] and body[tail_start].text == "" do
      tail_start = tail_start + 1
    end
  end

  -- scroll counts body rows up from the tail; 0 follows the newest lines.
  local max_scroll = math.max(0, tail_start - 1)
  local scroll_offset = math.min(math.max(0, math.floor(tonumber(scroll) or 0)), max_scroll)
  local body_start, body_end = 1, body_total
  if body_total > max_body then
    body_start = math.max(1, tail_start - scroll_offset)
    body_end = scroll_offset == 0 and body_total or math.min(body_total, body_start + max_body - 1)
  end
  local scroll_info = {
    scroll = scroll_offset,
    max_scroll = max_scroll,
    total = body_total,
    first = body_start,
    last = body_end,
    loader_rows = {},
  }

  if borderless and top[1] and scroll_info.max_scroll > 0 then
    local subtitle = "only these lines · j/k scroll"
    top[1] = {
      text = layout.title_row(title, subtitle, width),
      hls = { { hl_group = "KoanFloatTitle", col_start = 0, col_end = -1 } },
    }
  end

  local lines = {}
  local highlights = {}
  local input_row = 1

  local function append_row(entry)
    local row = #lines
    lines[row + 1] = entry.text
    if entry.frame_row then
      scroll_info.loader_rows[entry.frame_row] = row
    end
    if entry.is_input then
      input_row = row + 1
    end
    for _, hl in ipairs(entry.hls or {}) do
      highlights[#highlights + 1] = {
        line = row,
        hl_group = hl.hl_group,
        line_hl_group = hl.line_hl_group,
        col_start = hl.col_start,
        col_end = hl.col_end,
      }
    end
  end

  for _, entry in ipairs(top) do
    append_row(entry)
  end
  for i = body_start, body_end do
    append_row(body[i])
  end
  for _, entry in ipairs(bottom) do
    append_row(entry)
  end

  return lines, highlights, input_row, scroll_info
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

  stop_loader_timer()
  vim.api.nvim_clear_autocmds({ group = AUGROUP })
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

local function apply_highlights(buf, lines, hls)
  vim.api.nvim_buf_clear_namespace(buf, FLOAT_NS, 0, -1)
  for _, hl in ipairs(hls) do
    local row = hl.line
    if row >= 0 and row < #lines then
      if hl.line_hl_group then
        vim.api.nvim_buf_set_extmark(buf, FLOAT_NS, row, 0, {
          line_hl_group = hl.line_hl_group,
        })
      else
        local line_text = lines[row + 1] or ""
        local end_col = hl.col_end == -1 and #line_text or math.min(hl.col_end, #line_text)
        local start_col = math.min(hl.col_start or 0, end_col)
        vim.api.nvim_buf_set_extmark(buf, FLOAT_NS, row, start_col, {
          end_row = row,
          end_col = end_col,
          hl_group = hl.hl_group,
          hl_eol = hl.col_end == -1,
        })
      end
    end
  end
end

local function update_placeholder()
  if not state or not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(state.buf, PLACEHOLDER_NS, 0, -1)
  if is_input_state(state.thread) then
    return
  end
  local sel = state.thread and state.thread.selection
  if not sel then
    return
  end
  local row = (state.input_row or 1) - 1
  local line = vim.api.nvim_buf_get_lines(state.buf, row, row + 1, false)[1] or ""
  local typed = vim.trim((line:gsub("^›%s*", "")))
  if typed == "" then
    local col = math.min(#"› ", #line)
    vim.api.nvim_buf_set_extmark(state.buf, PLACEHOLDER_NS, row, col, {
      virt_text = {
        { string.format("Follow up on L%d–%d…", sel.start_line, sel.end_line), "KoanMuted" },
      },
      virt_text_pos = "overlay",
    })
  end
end

local function win_config(code_win, pos, width, sel, input_only)
  local cfg = {
    relative = "win",
    win = code_win,
    row = pos.row,
    col = pos.col,
    width = width,
    height = pos.height,
    border = config.options.border,
  }
  if config.options.border ~= "none" then
    cfg.title = " " .. title_text(sel) .. " "
    cfg.title_pos = "left"
    cfg.footer = parts_text(input_only and INPUT_FOOTER or ANSWER_FOOTER)
  end
  return cfg
end

local function place_popup(code_win, s, e, height)
  local pos = layout.place(code_win, s, e, height)
  if pos.height < height then
    local info = vim.fn.getwininfo(code_win)[1] or {}
    local win_h = info.height or vim.api.nvim_win_get_height(code_win)
    local border_h = config.options.border ~= "none" and 2 or 0
    local overlay_h = math.min(height, math.max(1, win_h - border_h))
    if overlay_h > pos.height then
      return { row = 0, col = pos.col, height = overlay_h }
    end
  end
  return pos
end

function M.refresh(thread)
  if thread and (not state or thread ~= state.thread) then
    sidebar.refresh(thread)
    return
  end
  M.redraw(thread)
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
  local turn_count = #((thr and thr.turns) or {})
  local same_thread = state.thread == thr
  if not same_thread or state.turn_count ~= turn_count then
    state.scroll = 0
  end
  state.thread = thr
  state.turn_count = turn_count
  local sel = thr.selection
  local info = vim.fn.getwininfo(state.code_win)[1] or {}
  local width = float_width(state.code_win, info.textoff or 0)
  local scroll = state.scroll or 0
  local lines, hls, input_row, scroll_info = M.build_lines(thr, width, nil, scroll)
  local height = math.min(MAX_HEIGHT, math.max(1, #lines))
  local pos = place_popup(state.code_win, sel.start_line, sel.end_line, height)
  if pos.height < #lines then
    lines, hls, input_row, scroll_info = M.build_lines(thr, width, pos.height, scroll)
  end
  local cursor = vim.api.nvim_win_get_cursor(state.win)
  local draft = vim.api.nvim_buf_get_lines(state.buf, state.input_row - 1, state.input_row, false)[1]
  local col = cursor[1] == state.input_row and cursor[2] or #"› "
  lines[input_row] = same_thread and draft or lines[input_row]
  state.input_row = input_row
  state.loader_rows = scroll_info.loader_rows
  state.loader_marks = {}
  state.scroll = scroll_info.scroll
  state.max_scroll = scroll_info.max_scroll

  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  apply_highlights(state.buf, lines, hls)
  update_placeholder()

  vim.api.nvim_win_set_config(
    state.win,
    win_config(state.code_win, pos, width, sel, is_input_state(thr))
  )

  pcall(vim.api.nvim_win_set_cursor, state.win, { input_row, math.min(col, #lines[input_row]) })

  local busy = thr.status == "thinking" or thr.status == "streaming"
  if busy then
    if not loader_timer then
      loader_timer = vim.uv.new_timer()
      local timer = loader_timer
      loader_timer:start(
        100,
        100,
        vim.schedule_wrap(function()
          if timer ~= loader_timer then
            return
          end
          if not state or not vim.api.nvim_buf_is_valid(state.buf) then
            stop_loader_timer()
            return
          end
          local status = state.thread.status
          if status ~= "thinking" and status ~= "streaming" then
            stop_loader_timer()
            return
          end
          loader_tick = (loader_tick % loader.CUBE_FRAMES) + 1
          local frame = loader.parts(status, loader_tick)
          for i, row in pairs(state.loader_rows) do
            state.loader_marks[i] = vim.api.nvim_buf_set_extmark(state.buf, FLOAT_NS, row, 0, {
              id = state.loader_marks[i], virt_text = frame[i], virt_text_pos = "overlay", strict = false,
            })
          end
        end)
      )
    end
  else
    stop_loader_timer()
  end
end

local function scroll_by(delta)
  if not state then
    return
  end
  local max_scroll = state.max_scroll or 0
  local next_scroll = math.max(0, math.min(max_scroll, (state.scroll or 0) + delta))
  if next_scroll == (state.scroll or 0) then
    return
  end
  state.scroll = next_scroll
  M.redraw(state.thread)
end

local function submit_prompt()
  if not state or not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    return
  end
  local count = vim.api.nvim_buf_line_count(state.buf)
  local row = math.max(1, math.min(count, state.input_row or count))
  local line = vim.api.nvim_buf_get_lines(state.buf, row - 1, row, false)[1] or ""
  local text = vim.trim((line:gsub("^›%s*", "")))
  if text == "" then
    return
  end
  vim.cmd("stopinsert")
  state.scroll = 0
  vim.api.nvim_buf_set_lines(state.buf, row - 1, row, false, { "› " })
  chat.send(state.thread, text, M.refresh)
end

local function move_to_sidebar()
  if not state then
    return
  end
  local thread = state.thread
  local sel = thread and thread.selection
  vim.cmd("stopinsert")
  close_float(false)
  sidebar.open()
  sidebar.render(thread)
  local placeholder = sel and string.format("Ask about L%d–%d…", sel.start_line, sel.end_line) or nil
  sidebar.focus_input(placeholder)
end

function M.open(to_sidebar)
  vim.cmd("normal! \27")
  close_float(true)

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

  local info = vim.fn.getwininfo(code_win)[1] or {}
  local width = float_width(code_win, info.textoff or 0)
  local lines, hls, input_row = M.build_lines(thread, width)
  local height = math.min(MAX_HEIGHT, math.max(1, #lines))
  local pos = place_popup(code_win, s, e, height)
  if pos.height < #lines then
    lines, hls, input_row = M.build_lines(thread, width, pos.height)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "koan"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  apply_highlights(buf, lines, hls)

  local cfg = win_config(code_win, pos, width, selection, true)
  cfg.style = "minimal"
  local win = vim.api.nvim_open_win(buf, true, cfg)

  vim.wo[win].winhighlight =
    "NormalFloat:KoanFloat,FloatTitle:KoanFloatTitle,FloatFooter:KoanMuted"
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].cursorline = false
  vim.wo[win].cursorcolumn = false
  vim.wo[win].list = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"

  highlight_selection(code_buf, s, e)

  state = {
    win = win,
    buf = buf,
    code_win = code_win,
    code_buf = code_buf,
    thread = thread,
    input_row = input_row,
    scroll = 0,
    max_scroll = 0,
  }

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = desc })
  end

  map({ "n", "i" }, "<CR>", submit_prompt, "Koan: submit question")
  map("n", "k", function()
    scroll_by(1)
  end, "Koan: scroll answer up")
  map("n", "j", function()
    scroll_by(-1)
  end, "Koan: scroll answer down")
  map("n", "<Up>", function()
    scroll_by(1)
  end, "Koan: scroll answer up")
  map("n", "<Down>", function()
    scroll_by(-1)
  end, "Koan: scroll answer down")
  map("n", "<C-u>", function()
    scroll_by(5)
  end, "Koan: scroll answer up")
  map("n", "<C-d>", function()
    scroll_by(-5)
  end, "Koan: scroll answer down")
  map("n", "<PageUp>", function()
    scroll_by(5)
  end, "Koan: scroll answer up")
  map("n", "<PageDown>", function()
    scroll_by(-5)
  end, "Koan: scroll answer down")
  map({ "n", "i" }, "<ScrollWheelUp>", function()
    scroll_by(3)
  end, "Koan: scroll answer up")
  map({ "n", "i" }, "<ScrollWheelDown>", function()
    scroll_by(-3)
  end, "Koan: scroll answer down")
  map("n", "q", function()
    close_float(true)
  end, "Koan: close ask float")
  map("n", "<Esc>", function()
    close_float(true)
  end, "Koan: close ask float")
  map("n", "n", function()
    if state then
      chat.next(state.thread, M.refresh)
    end
  end, "Koan: next hint")
  map("n", "r", function()
    if state then
      state.scroll = 0
      chat.retry(state.thread, M.refresh)
    end
  end, "Koan: retry request")
  map("n", "<C-c>", function()
    if state then
      chat.stop(state.thread)
      M.redraw(state.thread)
    end
  end, "Koan: stop request")
  map("n", "<C-o>", move_to_sidebar, "Koan: move thread to sidebar")

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = AUGROUP,
    buffer = buf,
    callback = update_placeholder,
  })

  vim.api.nvim_create_autocmd("CursorMoved", {
    group = AUGROUP,
    buffer = code_buf,
    callback = function()
      if not state or state.code_buf ~= code_buf then
        return true
      end
      if vim.api.nvim_get_current_win() ~= state.code_win then
        return
      end
      local row = vim.api.nvim_win_get_cursor(state.code_win)[1]
      local sel = state.thread and state.thread.selection
      if sel and (row < sel.start_line or row > sel.end_line) then
        close_float(true)
        return true
      end
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = AUGROUP,
    pattern = tostring(win),
    once = true,
    callback = function()
      close_float(true)
    end,
  })

  local col = math.min(#"› ", #(lines[input_row] or ""))
  pcall(vim.api.nvim_win_set_cursor, win, { input_row, col })
  vim.cmd("startinsert!")
end

return M
