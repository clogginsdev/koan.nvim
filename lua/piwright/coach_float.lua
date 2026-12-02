local config = require("piwright.config")
local layout = require("piwright.layout")
local sidebar = require("piwright.sidebar")

local M = {}

local NS = vim.api.nvim_create_namespace("piwright_coach_float")
local AUGROUP = vim.api.nvim_create_augroup("PiwrightCoachFloat", { clear = true })
local KEYS_PARTS = {
  { "n", "PiwrightText" },
  { " hint   ", "PiwrightMuted" },
  { "s", "PiwrightText" },
  { " mark solved   ", "PiwrightMuted" },
  { "d", "PiwrightText" },
  { " dismiss   ", "PiwrightMuted" },
  { "q", "PiwrightText" },
  { " close", "PiwrightMuted" },
}
local KEYS_LINE = "n hint   s mark solved   d dismiss   q close"

local active_win = nil
local active_buf = nil

local function title_parts(item)
  local lnum = item.line or 1
  if item.status == "still_off" then
    local stamp = os.date("%H:%M", item.rechecked or os.time())
    return "Still off", string.format("L%d · re-checked %s", lnum, stamp)
  end
  return "Something seems off", string.format("L%d · %s", lnum, config.options.model_name or "SubQ Savant")
end

local function current_code_line(item)
  local lnum = item.line or 1
  if item.bufnr and vim.api.nvim_buf_is_valid(item.bufnr) then
    local count = vim.api.nvim_buf_line_count(item.bufnr)
    if lnum >= 1 and lnum <= count then
      local line = vim.api.nvim_buf_get_lines(item.bufnr, lnum - 1, lnum, false)[1] or ""
      return vim.trim(line)
    end
  end
  return vim.trim(item.line_text or "")
end

local function find_code_win(bufnr)
  local cur = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(cur) and (vim.api.nvim_win_get_config(cur).relative or "") == "" then
    if not bufnr or vim.api.nvim_win_get_buf(cur) == bufnr then
      return cur
    end
  end
  if bufnr then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if (vim.api.nvim_win_get_config(win).relative or "") == "" and vim.api.nvim_win_get_buf(win) == bufnr then
        return win
      end
    end
  end
  return sidebar.code_win()
end

function M.is_open(bufnr)
  if not active_win or not vim.api.nvim_win_is_valid(active_win) then
    return false
  end
  if bufnr ~= nil then
    return active_buf == bufnr
  end
  return true
end

function M.close()
  local bufnr = active_buf
  active_buf = nil
  if active_win and vim.api.nvim_win_is_valid(active_win) then
    pcall(vim.api.nvim_win_close, active_win, true)
  end
  active_win = nil
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local coach = require("piwright.coach")
    if coach.buffers[bufnr] then
      coach.render(bufnr, { skip_quickfix = true })
    end
  end
end

function M.lines(item, width)
  width = type(width) == "number" and width or 56
  local lnum = item.line or 1
  local borderless = config.options.border == "none"
  local title, subtitle = title_parts(item)

  local lines = {}
  local highlights = {}

  local function add(text, group, eol)
    local row = #lines
    lines[row + 1] = text
    if group then
      highlights[#highlights + 1] = {
        line = row,
        hl_group = group,
        col_start = 0,
        col_end = eol and -1 or #text,
      }
    end
    return row
  end

  local function add_hl(row, group, col_start, col_end)
    highlights[#highlights + 1] = {
      line = row,
      hl_group = group,
      col_start = col_start,
      col_end = col_end,
    }
  end

  local function add_line_hl(row, group)
    highlights[#highlights + 1] = {
      line = row,
      line_hl_group = group,
    }
  end

  local function add_parts(parts)
    local text = ""
    local spans = {}
    for _, part in ipairs(parts) do
      local start_col = #text
      text = text .. part[1]
      if part[2] then
        spans[#spans + 1] = { start_col, #text, part[2] }
      end
    end
    local row = add(text)
    for _, span in ipairs(spans) do
      add_hl(row, span[3], span[1], span[2])
    end
    return row
  end

  if borderless then
    add(layout.title_row(title, subtitle, width), "PiwrightFloatTitle", true)
    add("")
  end

  local ltag = string.format("L%d", lnum)
  local code = current_code_line(item)
  local band_raw = code ~= "" and (ltag .. "  " .. code) or ltag
  local band_text = layout.truncate(band_raw, width)
  local band_row = add(band_text)
  add_line_hl(band_row, "PiwrightUser")
  add_hl(band_row, "PiwrightWarnText", 0, math.min(#ltag, #band_text))
  if #band_text > #ltag then
    add_hl(band_row, "PiwrightUser", #ltag, #band_text)
  end
  add("")

  if item.status == "still_off" then
    add("What still looks off", "PiwrightWarnText")
    for _, line in ipairs(layout.wrap(item.still_off or "", width)) do
      add(line, "PiwrightText")
    end
    add("")
    add("What I expected", "PiwrightText")
    for _, line in ipairs(layout.wrap(item.expected or "", width)) do
      add(line, "PiwrightText")
    end
  else
    for _, line in ipairs(layout.wrap(item.explanation or "", width)) do
      add(line, "PiwrightText")
    end

    local has_docs = (item.docs_source and item.docs_source ~= "")
      or (item.docs_quote and item.docs_quote ~= "")
      or (item.docs_url and item.docs_url ~= "")
    if has_docs then
      add("")
      local header_parts = { { "from docs", "PiwrightDocsTag" } }
      if item.docs_source and item.docs_source ~= "" then
        header_parts[2] = { "  " .. item.docs_source, "PiwrightMuted" }
      end
      add_parts(header_parts)

      if item.docs_quote and item.docs_quote ~= "" then
        for _, line in ipairs(layout.wrap(item.docs_quote, math.max(10, width - 2))) do
          local row = add("▎ " .. line, "PiwrightDocs", true)
          add_line_hl(row, "PiwrightDocs")
        end
      end
      if item.docs_url and item.docs_url ~= "" then
        local uline = layout.truncate("▎ " .. item.docs_url, width)
        local row = add(uline)
        add_line_hl(row, "PiwrightDocs")
        add_hl(row, "PiwrightDocs", 0, math.min(#"▎ ", #uline))
        if #uline > #"▎ " then
          add_hl(row, "PiwrightMuted", #"▎ ", #uline)
        end
      end
    end
  end

  if borderless then
    add("")
    add_parts(KEYS_PARTS)
  end

  return lines, highlights
end

local function apply_highlights(buf, lines, hls)
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  for _, hl in ipairs(hls) do
    local row = hl.line
    if row >= 0 and row < #lines then
      if hl.line_hl_group then
        vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
          line_hl_group = hl.line_hl_group,
        })
      else
        local line_text = lines[row + 1] or ""
        local end_col = hl.col_end == -1 and #line_text or math.min(hl.col_end, #line_text)
        local start_col = math.min(hl.col_start or 0, end_col)
        vim.api.nvim_buf_set_extmark(buf, NS, row, start_col, {
          end_row = row,
          end_col = end_col,
          hl_group = hl.hl_group,
          hl_eol = hl.col_end == -1,
        })
      end
    end
  end
end

function M.open(item)
  if not item then
    return
  end
  M.close()

  local code_win = find_code_win(item.bufnr)
  local info = vim.fn.getwininfo(code_win)[1] or {}
  local col = info.textoff or 0
  local win_w = vim.api.nvim_win_get_width(code_win)
  local width = math.max(20, math.min(60, win_w - col))

  local lines, hls = M.lines(item, width)
  local height = math.min(#lines, math.max(1, vim.o.lines - 4))
  local lnum = item.line or 1
  local pos = layout.place(code_win, lnum, lnum, height)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "piwright"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  apply_highlights(buf, lines, hls)
  vim.bo[buf].modifiable = false

  local win_cfg = {
    relative = "win",
    win = code_win,
    row = pos.row,
    col = pos.col,
    width = width,
    height = pos.height,
    style = "minimal",
    border = config.options.border,
  }
  if config.options.border ~= "none" then
    local title, subtitle = title_parts(item)
    win_cfg.title = " " .. title .. " · " .. subtitle .. " "
    win_cfg.title_pos = "left"
    win_cfg.footer = KEYS_LINE
  end

  active_buf = item.bufnr or vim.api.nvim_win_get_buf(code_win)
  active_win = vim.api.nvim_open_win(buf, true, win_cfg)

  vim.wo[active_win].winhighlight =
    "NormalFloat:PiwrightFloat,FloatTitle:PiwrightFloatTitle,FloatFooter:PiwrightMuted"
  vim.wo[active_win].wrap = true
  vim.wo[active_win].linebreak = true
  vim.wo[active_win].number = false
  vim.wo[active_win].relativenumber = false
  vim.wo[active_win].cursorline = false
  vim.wo[active_win].cursorcolumn = false
  vim.wo[active_win].list = false
  vim.wo[active_win].signcolumn = "no"
  vim.wo[active_win].foldcolumn = "0"

  local coach = require("piwright.coach")
  if active_buf and vim.api.nvim_buf_is_valid(active_buf) and coach.buffers[active_buf] then
    coach.render(active_buf, { skip_quickfix = true })
  end

  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "n", function()
    M.close()
    coach.hint(item)
  end, opts)
  vim.keymap.set("n", "s", function()
    M.close()
    coach.solve(item)
  end, opts)
  vim.keymap.set("n", "d", function()
    M.close()
    coach.dismiss(item)
  end, opts)
  vim.keymap.set("n", "q", M.close, opts)
  vim.keymap.set("n", "<Esc>", M.close, opts)

  local win = active_win
  local code_buf = active_buf
  vim.api.nvim_create_autocmd("WinClosed", {
    group = AUGROUP,
    pattern = tostring(win),
    once = true,
    callback = function()
      if active_win == win then
        active_win = nil
        active_buf = nil
        vim.schedule(function()
          if code_buf and vim.api.nvim_buf_is_valid(code_buf) and coach.buffers[code_buf] then
            coach.render(code_buf, { skip_quickfix = true })
          end
        end)
      end
    end,
  })

  return active_win
end

return M
