local chat = require("piwright.chat")
local config = require("piwright.config")
local hints = require("piwright.hints")

local M = {}

local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local HL_NS = vim.api.nvim_create_namespace("piwright_sidebar")
local INPUT_NS = vim.api.nvim_create_namespace("piwright_sidebar_input")
local AUGROUP = vim.api.nvim_create_augroup("PiwrightSidebar", { clear = true })

local transcript_buf = nil
local input_buf = nil
local transcript_win = nil
local input_win = nil
local last_code_win = nil
local input_placeholder = nil
local spinner_timer = nil
local spinner_idx = 1

local function is_piwright_win(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  if win == transcript_win or win == input_win then
    return true
  end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].filetype == "piwright"
end

local function is_normal_code_win(win)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  if is_piwright_win(win) then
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

local function add_offline_block(add)
  add("✕ Can't reach " .. (config.options.model_name or "SubQ Savant"), "PiwrightError")
  add(
    string.format(
      "No response after %d s. Your question is kept and nothing in your buffer changed. Keep coding.",
      config.options.timeout_seconds or 30
    ),
    "PiwrightText"
  )
  add("r retry   :checkhealth piwright", "PiwrightMuted")
  add(
    "Coach review skips scans while offline. Comments already in your code stay put.",
    "PiwrightMuted"
  )
  add(
    string.format(
      'Retrying on its own in %d s. Model and endpoint are set in require("piwright").setup().',
      config.options.retry_seconds or 20
    ),
    "PiwrightMuted"
  )
end

function M.build_lines(thread, file_name)
  local lines = {}
  local highlights = {}

  local function add(text, hl_group)
    local row = #lines
    lines[row + 1] = text
    if hl_group then
      highlights[#highlights + 1] = {
        line = row,
        hl_group = hl_group,
        col_start = 0,
        col_end = -1,
      }
    end
    return row
  end

  local function add_hl(row, hl_group, col_start, col_end)
    highlights[#highlights + 1] = {
      line = row,
      hl_group = hl_group,
      col_start = col_start,
      col_end = col_end,
    }
  end

  local function add_selection(sel, fallback_file)
    local tail = vim.fn.fnamemodify((thread and thread.file) or fallback_file or "", ":t")
    if tail == "" then
      tail = "[No Name]"
    end
    add(string.format("%s:%d–%d  selection", tail, sel.start_line, sel.end_line), "PiwrightMuted")
    for _, line in ipairs(sel.lines or {}) do
      add("▎ " .. line, "PiwrightMuted")
    end
    add("")
  end

  local header_row = add("π piwright  coach")
  add_hl(header_row, "PiwrightTutor", 0, #"π")
  add_hl(header_row, "PiwrightMuted", #"π piwright  ", -1)

  local display_file = (file_name and file_name ~= "") and file_name or "[No Name]"
  add(display_file, "PiwrightMuted")
  add("")

  local turns = thread and thread.turns or {}
  if not thread or #turns == 0 then
    local user_name = config.options.user_name
    local greeting
    if user_name and user_name ~= "" then
      greeting = "Hi "
        .. user_name
        .. ". I'm here to coach. You write the code; I'll help you think it through."
    else
      greeting = "Hi. I'm here to coach. You write the code; I'll help you think it through."
    end

    add(greeting, "PiwrightText")
    add("")
    add("What do you need?", "PiwrightText")
    add("")
    local r1 = add("1  Getting started   plan the first steps")
    add_hl(r1, "PiwrightTutor", 0, 1)
    add_hl(r1, "PiwrightMuted", 21, -1)
    local r2 = add("2  I'm stuck         hints, one level at a time")
    add_hl(r2, "PiwrightTutor", 0, 1)
    add_hl(r2, "PiwrightMuted", 21, -1)
    local r3 = add("3  Review            notes on what you wrote")
    add_hl(r3, "PiwrightTutor", 0, 1)
    add_hl(r3, "PiwrightMuted", 21, -1)
    add("")
    add("Or select lines and press <leader>pa to ask about them.", "PiwrightMuted")

    if thread and thread.selection then
      add("")
      add_selection(thread.selection, display_file)
    end
  else
    local last_tutor_idx = nil
    local last_steps_idx = nil
    for i, turn in ipairs(turns) do
      if turn.role == "assistant" and turn.kind ~= "error" and turn.kind ~= "note" then
        last_tutor_idx = i
      end
      if turn.kind == "steps" then
        last_steps_idx = i
      end
    end

    local shown_selection = false
    for i, turn in ipairs(turns) do
      if turn.role == "user" and thread.selection and not shown_selection then
        shown_selection = true
        add_selection(thread.selection, display_file)
      end

      if turn.kind == "error" then
        add_offline_block(add)
      elseif turn.kind == "note" then
        for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
          add(line, "PiwrightMuted")
        end
      elseif turn.role == "user" then
        local stamp = os.date("%H:%M", turn.time or thread.created or os.time())
        local row = add("you  " .. stamp)
        add_hl(row, "PiwrightUser", 0, 3)
        add_hl(row, "PiwrightMuted", 5, -1)
        for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
          add(line, "PiwrightUser")
        end
      else
        local stamp = os.date("%H:%M", turn.time or thread.created or os.time())
        local row = add("tutor  " .. stamp)
        add_hl(row, "PiwrightTutor", 0, 5)
        add_hl(row, "PiwrightMuted", 7, -1)
        for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
          add(line, "PiwrightText")
        end

        if turn.kind == "steps" and i == last_steps_idx and thread.steps and #thread.steps.items > 0 then
          add("")
          for idx, item in ipairs(thread.steps.items) do
            local label = string.format("%d  %s", idx, item.title or "")
            if idx == thread.steps.current then
              add(label .. "  now", "PiwrightHint")
            else
              add(label, "PiwrightText")
            end
            add("   " .. (item.question or ""), "PiwrightMuted")
          end
          add("")
          add("<leader>pn  next step when ready", "PiwrightMuted")
          add(string.format("%d steps shown, more later", #thread.steps.items), "PiwrightMuted")
        end

        if thread.mode == "stuck" and i == last_tutor_idx and thread.hints then
          add("")
          for n = 1, 3 do
            add(hints.header(thread.hints, n), "PiwrightHint")
          end
          add(hints.bar(thread.hints.level), "PiwrightHint")
          add("<leader>pn next hint   <leader>pb back", "PiwrightMuted")
        end
      end

      add("")
    end
  end

  if thread then
    if thread.status == "offline" then
      add_offline_block(add)
    elseif thread.status == "error" then
      add("✕ " .. (thread.error or "Request failed"), "PiwrightError")
      add("r retry   :checkhealth piwright", "PiwrightMuted")
    elseif thread.status == "thinking" or thread.status == "streaming" then
      add("▍", "PiwrightTutor")
    elseif thread.status == "stopped" then
      local last = turns[#turns]
      if not (last and last.kind == "note" and last.content == "stopped") then
        add("stopped", "PiwrightMuted")
      end
    end
  end

  return lines, highlights
end

local function stop_spinner()
  if spinner_timer then
    pcall(spinner_timer.stop, spinner_timer)
    pcall(spinner_timer.close, spinner_timer)
    spinner_timer = nil
  end
end

local function update_winbar()
  if not transcript_win or not vim.api.nvim_win_is_valid(transcript_win) then
    stop_spinner()
    return
  end

  local current = chat.current
  local busy = current and (current.status == "thinking" or current.status == "streaming")
  if busy then
    local frame = SPINNER[spinner_idx]
    vim.wo[transcript_win].winbar = frame .. " " .. current.status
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
            vim.wo[transcript_win].winbar = "π piwright  coach"
            return
          end
          spinner_idx = (spinner_idx % #SPINNER) + 1
          vim.wo[transcript_win].winbar = SPINNER[spinner_idx] .. " " .. thr.status
        end)
      )
    end
  else
    stop_spinner()
    vim.wo[transcript_win].winbar = "π piwright  coach"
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
      virt_text = { { placeholder, "PiwrightMuted" } },
      virt_text_pos = "overlay",
    })
  end

  local last_row = math.max(0, #lines - 1)
  vim.api.nvim_buf_set_extmark(input_buf, INPUT_NS, last_row, 0, {
    virt_lines = {
      { { "<CR> send · <C-s> send in insert · q close", "PiwrightMuted" } },
    },
  })
end

local function apply_win_options(win)
  vim.wo[win].winhighlight =
    "Normal:PiwrightNormal,WinSeparator:PiwrightSeparator,EndOfBuffer:PiwrightNormal"
  vim.wo[win].fillchars = "vert: ,eob: "
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].winfixwidth = true
end

local function setup_buffer_base(buf)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "piwright"
end

local function jump_from_transcript()
  local line = vim.trim(vim.api.nvim_get_current_line())
  local num_str = line:match("^L(%d+)")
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
end

local function pick_if_empty(key)
  if not chat.current or #(chat.current.turns or {}) == 0 then
    require("piwright.picker").choose(key)
  end
end

local function ensure_transcript_buf()
  if transcript_buf and vim.api.nvim_buf_is_valid(transcript_buf) then
    return transcript_buf
  end

  transcript_buf = vim.api.nvim_create_buf(false, true)
  setup_buffer_base(transcript_buf)
  vim.bo[transcript_buf].modifiable = false

  local opts = { buffer = transcript_buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", M.close, opts)
  vim.keymap.set("n", "r", function()
    if chat.current then
      chat.retry(chat.current, M.render)
    end
  end, opts)
  vim.keymap.set("n", "<C-c>", function()
    if chat.current then
      chat.stop(chat.current)
      M.render(chat.current)
    end
  end, opts)
  vim.keymap.set("n", "<CR>", jump_from_transcript, opts)
  vim.keymap.set("n", "1", function()
    pick_if_empty("start")
  end, opts)
  vim.keymap.set("n", "2", function()
    pick_if_empty("stuck")
  end, opts)
  vim.keymap.set("n", "3", function()
    pick_if_empty("review")
  end, opts)

  return transcript_buf
end

local function submit_from_input()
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

  local opts = { buffer = input_buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", submit_from_input, opts)
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd("stopinsert")
    submit_from_input()
  end, opts)
  vim.keymap.set("n", "q", M.close, opts)
  vim.keymap.set("n", "<C-c>", function()
    if chat.current then
      chat.stop(chat.current)
      M.render(chat.current)
    end
  end, opts)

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

  local tbuf = ensure_transcript_buf()
  local ibuf = ensure_input_buf()
  local width = math.max(20, math.floor(vim.o.columns * (config.options.sidebar.width or 0.33)))

  transcript_win = vim.api.nvim_open_win(tbuf, false, {
    split = config.options.sidebar.position,
    win = -1,
    width = width,
  })
  apply_win_options(transcript_win)

  input_win = vim.api.nvim_open_win(ibuf, false, {
    split = "below",
    win = transcript_win,
    height = 3,
  })
  apply_win_options(input_win)
  vim.wo[input_win].winfixheight = true

  M.render(chat.current)
  update_input_extmarks()
end

function M.close()
  stop_spinner()
  if input_win and vim.api.nvim_win_is_valid(input_win) then
    pcall(vim.api.nvim_win_close, input_win, true)
  end
  if transcript_win and vim.api.nvim_win_is_valid(transcript_win) then
    pcall(vim.api.nvim_win_close, transcript_win, true)
  end
  input_win = nil
  transcript_win = nil
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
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

  chat.send(chat.current, text, M.render)
end

function M.render(thread)
  if thread ~= nil then
    chat.current = thread
  end

  if not M.is_open() then
    return
  end

  local tbuf = ensure_transcript_buf()
  local old_count = vim.api.nvim_buf_line_count(tbuf)
  local cursor_row = vim.api.nvim_win_get_cursor(transcript_win)[1]
  local at_bottom = cursor_row >= old_count

  local current = chat.current
  local file_name = current_file_tail(current)
  local lines, hls = M.build_lines(current, file_name)

  vim.bo[tbuf].modifiable = true
  vim.api.nvim_buf_set_lines(tbuf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(tbuf, HL_NS, 0, -1)

  for _, hl in ipairs(hls) do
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

  vim.bo[tbuf].modifiable = false

  if at_bottom and #lines > 0 then
    pcall(vim.api.nvim_win_set_cursor, transcript_win, { #lines, 0 })
  end

  update_winbar()
  update_input_extmarks()
end

return M
