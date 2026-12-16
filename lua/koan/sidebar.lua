local chat = require("koan.chat")
local config = require("koan.config")
local transcript = require("koan.transcript")

local M = {}

local SPINNER = require("koan.loader").FRAMES
local SIDEBAR_FILLCHARS =
  "vert: ,horiz: ,horizup: ,horizdown: ,vertleft: ,vertright: ,verthoriz: ,eob: "

local HL_NS = vim.api.nvim_create_namespace("koan_sidebar")
local INPUT_NS = vim.api.nvim_create_namespace("koan_sidebar_input")
local AUGROUP = vim.api.nvim_create_augroup("KoanSidebar", { clear = true })

local transcript_buf = nil
local input_buf = nil
local transcript_win = nil
local input_win = nil
local last_code_win = nil
local saved_code_win = nil
local input_placeholder = nil
local spinner_timer = nil
local spinner_idx = 1
local RENDER_INTERVAL_MS = 50
local render_timer = nil
local pending_thread = nil
local closing = false

local function is_koan_win(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  if win == transcript_win or win == input_win then
    return true
  end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].filetype == "koan"
end

local function is_normal_code_win(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  if is_koan_win(win) then
    return false
  end
  local cfg = vim.api.nvim_win_get_config(win)
  return (cfg.relative or "") == ""
end

vim.api.nvim_create_autocmd("WinEnter", {
  group = AUGROUP,
  callback = function()
    local win = vim.api.nvim_get_current_win()
    if is_normal_code_win(win) then
      last_code_win = win
    end
  end,
})

function M.code_win()
  if is_normal_code_win(last_code_win) then
    return last_code_win
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if is_normal_code_win(win) then
      last_code_win = win
      return win
    end
  end
  return vim.api.nvim_get_current_win()
end

local function current_file_tail(thread)
  local name = ""
  if thread and thread.file and thread.file ~= "" then
    name = thread.file
  else
    local win = M.code_win()
    if win and vim.api.nvim_win_is_valid(win) then
      name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
    end
  end
  local tail = vim.fn.fnamemodify(name, ":t")
  if tail == "" then
    return "[No Name]"
  end
  return tail
end

function M.build_lines(thread, width)
  return transcript.build(thread, width)
end

local function stop_spinner()
  if spinner_timer then
    pcall(spinner_timer.stop, spinner_timer)
    pcall(spinner_timer.close, spinner_timer)
    spinner_timer = nil
  end
end

local function stop_render_timer()
  if render_timer then
    pcall(render_timer.stop, render_timer)
    pcall(render_timer.close, render_timer)
    render_timer = nil
  end
  pending_thread = nil
end

local function is_busy(thread)
  return thread ~= nil and (thread.status == "thinking" or thread.status == "streaming")
end

local function format_winbar()
  local left = "%#KoanTutor#π %#KoanText#koan  %#KoanMuted#coach"
  local right = {}

  local current = chat.current
  if current and (current.status == "thinking" or current.status == "streaming") then
    right[#right + 1] = "%#KoanTutor#" .. SPINNER[spinner_idx] .. " " .. current.status
  end

  local win = M.code_win()
  local code_buf = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_buf(win) or nil
  if code_buf then
    local ok_coach, coach = pcall(require, "koan.coach")
    if ok_coach and type(coach) == "table" and type(coach.summary) == "function" then
      local ok_sum, summary = pcall(coach.summary, code_buf)
      if ok_sum and type(summary) == "string" and summary ~= "" then
        local count_text = summary:match("(%d+ open)")
        if count_text then
          right[#right + 1] = "%#KoanGhostSign#◆ %#KoanText#" .. count_text
        end
      end
    end
  end

  local tail = current_file_tail(current):gsub("%%", "%%%%")
  right[#right + 1] = "%#KoanMuted#" .. tail

  return left .. "%=" .. table.concat(right, "  ")
end

local function update_winbar()
  if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) then
    stop_spinner()
    return
  end

  local current = chat.current
  local busy = current and (current.status == "thinking" or current.status == "streaming")
  vim.wo[transcript_win].winbar = format_winbar()
  if busy then
    if not spinner_timer then
      spinner_timer = vim.uv.new_timer()
      spinner_timer:start(
        100,
        100,
        vim.schedule_wrap(function()
          if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) then
            stop_spinner()
            return
          end
          local thr = chat.current
          if not thr or (thr.status ~= "thinking" and thr.status ~= "streaming") then
            stop_spinner()
            vim.wo[transcript_win].winbar = format_winbar()
            return
          end
          spinner_idx = (spinner_idx % #SPINNER) + 1
          vim.wo[transcript_win].winbar = format_winbar()
        end)
      )
    end
  else
    stop_spinner()
  end
end

local function update_input_extmarks()
  if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then
    return
  end

  vim.api.nvim_buf_clear_namespace(input_buf, INPUT_NS, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(input_buf, 0, -1, false)
  local text = vim.trim(table.concat(lines, "\n"))

  if text == "" then
    local placeholder = input_placeholder
    if not placeholder or placeholder == "" then
      placeholder = "› Ask about " .. current_file_tail(chat.current) .. "…"
    end
    vim.api.nvim_buf_set_extmark(input_buf, INPUT_NS, 0, 0, {
      virt_text = { { placeholder, "KoanMuted" } },
      virt_text_pos = "overlay",
    })
  end

  local last_row = math.max(0, #lines - 1)
  vim.api.nvim_buf_set_extmark(input_buf, INPUT_NS, last_row, 0, {
    virt_lines = {
      { { "<CR> send · <C-j> newline · q close", "KoanMuted" } },
    },
  })
end

local function append_opt(current, item)
  if current == nil or current == "" then
    return item
  end
  return current .. "," .. item
end

local function style_code_win(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if saved_code_win and saved_code_win.win == win then
    return
  end
  saved_code_win = {
    win = win,
    fillchars = vim.wo[win].fillchars,
    winhighlight = vim.wo[win].winhighlight,
  }
  vim.wo[win].fillchars = append_opt(saved_code_win.fillchars, "vert: ")
  vim.wo[win].winhighlight =
    append_opt(saved_code_win.winhighlight, "WinSeparator:KoanSeparator")
end

local function restore_code_win()
  if not saved_code_win then
    return
  end
  local saved = saved_code_win
  saved_code_win = nil
  if saved.win and vim.api.nvim_win_is_valid(saved.win) then
    vim.wo[saved.win].fillchars = saved.fillchars
    vim.wo[saved.win].winhighlight = saved.winhighlight
  end
end

local function apply_win_options(win, is_input)
  if is_input then
    vim.wo[win].winhighlight =
      "Normal:KoanFloat,WinSeparator:KoanSeparator,EndOfBuffer:KoanNormal"
  else
    vim.wo[win].winhighlight =
      "Normal:KoanNormal,WinSeparator:KoanSeparator,EndOfBuffer:KoanNormal,WinBar:KoanNormal,WinBarNC:KoanNormal"
    vim.wo[win].breakindent = true
  end
  vim.wo[win].fillchars = SIDEBAR_FILLCHARS
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].statuscolumn = ""
  vim.wo[win].list = false
  vim.wo[win].cursorline = false
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].winfixwidth = not is_input
end

local function setup_buffer_base(buf)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "koan"
end

local function jump_from_transcript()
  local line = vim.trim(vim.api.nvim_get_current_line())
  local coach_num = line:match("^◆%s*L(%d+)")
  local num_str = coach_num or line:match("^L(%d+)")
  if not num_str then
    return
  end

  local win = M.code_win()
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end

  local buf = vim.api.nvim_win_get_buf(win)
  local max_line = vim.api.nvim_buf_line_count(buf)
  local lnum = math.max(1, math.min(max_line, tonumber(num_str)))
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { lnum, 0 })

  if coach_num then
    local coach = require("koan.coach")
    local item = coach.item_at_cursor()
    if item then
      require("koan.coach_float").open(item)
    end
  end
end

local function pick_if_empty(key)
  if not chat.current or #(chat.current.turns or {}) == 0 then
    require("koan.picker").choose(key)
  end
end

local function ensure_transcript_buf()
  if transcript_buf and vim.api.nvim_buf_is_valid(transcript_buf) then
    return transcript_buf
  end

  transcript_buf = vim.api.nvim_create_buf(false, true)
  setup_buffer_base(transcript_buf)
  vim.bo[transcript_buf].modifiable = false

  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = transcript_buf, silent = true, nowait = true, desc = desc })
  end

  map("q", M.close, "Koan: close sidebar")
  map("r", function()
    if chat.current then
      chat.retry(chat.current, M.refresh)
    end
  end, "Koan: retry request")
  map("<C-c>", function()
    if chat.current then
      chat.stop(chat.current)
      M.render(chat.current)
    end
  end, "Koan: stop request")
  map("<CR>", jump_from_transcript, "Koan: jump to line")
  map("i", function()
    M.focus_input()
  end, "Koan: type a message")
  map("a", function()
    M.focus_input()
  end, "Koan: type a message")
  map("1", function()
    pick_if_empty("start")
  end, "Koan: get started")
  map("2", function()
    pick_if_empty("stuck")
  end, "Koan: get a hint")
  map("3", function()
    pick_if_empty("review")
  end, "Koan: review file")

  return transcript_buf
end

local function submit_from_input()
  if chat.current and not chat.can_send(chat.current) then
    return
  end
  if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(input_buf, 0, -1, false)
  local text = vim.trim(table.concat(lines, "\n"))
  vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { "" })
  update_input_extmarks()
  if text ~= "" then
    M.submit(text)
  end
end

local function ensure_input_buf()
  if input_buf and vim.api.nvim_buf_is_valid(input_buf) then
    return input_buf
  end

  input_buf = vim.api.nvim_create_buf(false, true)
  setup_buffer_base(input_buf)
  vim.bo[input_buf].modifiable = true

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = input_buf, silent = true, nowait = true, desc = desc })
  end

  map("n", "<CR>", submit_from_input, "Koan: send message")
  map("i", "<CR>", submit_from_input, "Koan: send message")
  map("n", "1", function()
    pick_if_empty("start")
  end, "Koan: get started")
  map("n", "2", function()
    pick_if_empty("stuck")
  end, "Koan: get a hint")
  map("n", "3", function()
    pick_if_empty("review")
  end, "Koan: review file")
  map("n", "q", M.close, "Koan: close sidebar")
  map("n", "<C-c>", function()
    if chat.current then
      chat.stop(chat.current)
      M.render(chat.current)
    end
  end, "Koan: stop request")

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = AUGROUP,
    buffer = input_buf,
    callback = update_input_extmarks,
  })

  return input_buf
end

function M.is_open()
  return transcript_win ~= nil and vim.api.nvim_win_is_valid(transcript_win)
end

function M.open()
  if M.is_open() then
    M.render(chat.current)
    return
  end

  local cur = vim.api.nvim_get_current_win()
  if is_normal_code_win(cur) then
    last_code_win = cur
  end
  style_code_win(M.code_win())

  local tbuf = ensure_transcript_buf()
  local ibuf = ensure_input_buf()
  local cols = math.max(1, vim.o.columns)
  local frac = tonumber(config.options.sidebar.width) or 0.33
  local width = math.floor(cols * frac)
  width = math.max(10, math.min(width, math.max(10, cols - 20)))

  local position = config.options.sidebar.position
  if position ~= "left" and position ~= "right" then
    position = "right"
  end
  transcript_win = vim.api.nvim_open_win(tbuf, false, {
    split = position,
    win = -1,
    width = width,
  })
  apply_win_options(transcript_win, false)

  input_win = vim.api.nvim_open_win(ibuf, false, {
    split = "below",
    win = transcript_win,
    height = 3,
  })
  apply_win_options(input_win, true)
  vim.wo[input_win].winfixheight = true

  local function watch(win)
    vim.api.nvim_create_autocmd("WinClosed", {
      group = AUGROUP,
      pattern = tostring(win),
      once = true,
      callback = function()
        if closing then
          return
        end
        vim.schedule(function()
          if not closing then
            M.close()
          end
        end)
      end,
    })
  end
  watch(transcript_win)
  watch(input_win)

  M.render(chat.current)
  update_input_extmarks()
end

function M.close()
  if closing then
    return
  end
  closing = true
  pcall(vim.cmd, "stopinsert")
  stop_spinner()
  stop_render_timer()

  local t, i = transcript_win, input_win
  local cur = vim.api.nvim_get_current_win()
  transcript_win = nil
  input_win = nil

  if cur == t or cur == i then
    local code = M.code_win()
    if code and vim.api.nvim_win_is_valid(code) and code ~= t and code ~= i then
      pcall(vim.api.nvim_set_current_win, code)
    end
  end
  if i and vim.api.nvim_win_is_valid(i) then
    pcall(vim.api.nvim_win_close, i, true)
  end
  if t and vim.api.nvim_win_is_valid(t) then
    pcall(vim.api.nvim_win_close, t, true)
  end
  restore_code_win()
  closing = false
end

function M.is_focused()
  local cur = vim.api.nvim_get_current_win()
  return (transcript_win ~= nil and cur == transcript_win)
    or (input_win ~= nil and cur == input_win)
end

function M.toggle()
  if M.is_open() then
    if M.is_focused() then
      M.close()
    else
      M.focus_input()
    end
  else
    M.open()
    M.focus_input()
  end
end

function M.focus_input(placeholder)
  if not M.is_open() then
    M.open()
  end
  input_placeholder = placeholder
  update_input_extmarks()
  if input_win and vim.api.nvim_win_is_valid(input_win) then
    vim.api.nvim_set_current_win(input_win)
    vim.cmd("startinsert!")
  end
end

function M.submit(text)
  text = vim.trim(text or "")
  if text == "" then
    return
  end

  input_placeholder = nil
  if not chat.current then
    local win = M.code_win()
    local buf = (win and vim.api.nvim_win_is_valid(win)) and vim.api.nvim_win_get_buf(win)
      or vim.api.nvim_get_current_buf()
    chat.current = chat.new_thread(buf, { source = "sidebar", mode = "ask" })
  end

  chat.send(chat.current, text, M.refresh)
end

local function render_now(thread)
  if thread ~= chat.current or not M.is_open() then
    return
  end

  local tbuf = ensure_transcript_buf()
  local old_count = vim.api.nvim_buf_line_count(tbuf)
  local cursor_row = vim.api.nvim_win_get_cursor(transcript_win)[1]
  local at_bottom = cursor_row >= old_count

  local current = chat.current
  local width = vim.api.nvim_win_get_width(transcript_win)
  local lines, hls = M.build_lines(current, width)

  vim.bo[tbuf].modifiable = true
  vim.api.nvim_buf_set_lines(tbuf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(tbuf, HL_NS, 0, -1)

  for _, hl in ipairs(hls) do
    if hl.line_hl_group then
      vim.api.nvim_buf_set_extmark(tbuf, HL_NS, hl.line, 0, {
        line_hl_group = hl.line_hl_group,
      })
    else
      local line_text = lines[hl.line + 1] or ""
      local end_col = hl.col_end == -1 and #line_text or math.min(hl.col_end, #line_text)
      local start_col = math.min(hl.col_start or 0, end_col)
      vim.api.nvim_buf_set_extmark(tbuf, HL_NS, hl.line, start_col, {
        end_row = hl.line,
        end_col = end_col,
        hl_group = hl.hl_group,
        hl_eol = hl.col_end == -1,
      })
    end
  end

  vim.bo[tbuf].modifiable = false

  if at_bottom and #lines > 0 then
    pcall(vim.api.nvim_win_set_cursor, transcript_win, { #lines, 0 })
  end

  update_winbar()
  update_input_extmarks()
end

-- Only explicit navigation selects a thread. Async callbacks use refresh.
function M.render(thread)
  if thread ~= nil and thread ~= chat.current then
    chat.current = thread
    if input_buf and vim.api.nvim_buf_is_valid(input_buf) then
      vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { "" })
      input_placeholder = nil
    end
  end
  M.refresh(chat.current)
end

function M.refresh(thread)
  if thread ~= chat.current then
    return
  end
  local current = chat.current
  if not is_busy(current) then
    stop_render_timer()
    render_now(current)
    return
  end

  pending_thread = current
  if render_timer then
    return
  end

  render_timer = vim.uv.new_timer()
  local timer = render_timer
  render_timer:start(
    RENDER_INTERVAL_MS,
    0,
    vim.schedule_wrap(function()
      if timer ~= render_timer then
        return
      end
      local thread = pending_thread or chat.current
      stop_render_timer()
      render_now(thread)
    end)
  )
end

M.stop_render_timer = stop_render_timer

return M
