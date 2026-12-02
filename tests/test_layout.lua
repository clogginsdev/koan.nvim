local h = require("helpers")
local layout = require("piwright.layout")

local T = {}

function T.split_aligns_right_and_returns_byte_col()
  local text, col = layout.split("tutor", "getting started", 40)
  h.eq(vim.fn.strdisplaywidth(text), 40)
  h.eq(text:sub(col + 1), "getting started")

  local utf8_left = "Hint 2/3  ■■□"
  local utext, ucol = layout.split(utf8_left, "I'm stuck", 40)
  h.eq(vim.fn.strdisplaywidth(utext), 40)
  h.eq(utext:sub(ucol + 1), "I'm stuck")
  h.ok(ucol > vim.fn.strdisplaywidth(utf8_left))
end

function T.split_uses_at_least_two_spaces()
  local text, col = layout.split("very long left label", "right label", 10)
  h.eq(text, "very long left label  right label")
  h.eq(col, #"very long left label  ")
end

function T.truncate_cuts_to_display_width_with_ellipsis()
  h.eq(layout.truncate("short", 10), "short")
  h.eq(layout.truncate("1234567890", 10), "1234567890")
  h.eq(layout.truncate("12345678901", 10), "123456789…")
  h.eq(vim.fn.strdisplaywidth(layout.truncate("▎ 37  this.tokens += elapsed * this.opts.refillPerSecond;", 30)), 30)
  h.ok(vim.endswith(layout.truncate("▎ 37  this.tokens += elapsed * this.opts.refillPerSecond;", 30), "…"))
  h.eq(layout.truncate("hello", 1), "…")
  h.eq(layout.truncate("hello", 0), "")
end

function T.title_row_pads_left_and_right_to_width()
  local row, rcol = layout.title_row("Ask about L34–39", "piwright", 60)
  h.eq(vim.fn.strdisplaywidth(row), 60)
  h.ok(vim.startswith(row, " Ask about L34–39"))
  h.eq(row:sub(rcol + 1), "piwright ")

  local crow, crcol = layout.title_row("Something seems off", "L43 · SubQ Savant", 56)
  h.eq(vim.fn.strdisplaywidth(crow), 56)
  h.ok(vim.startswith(crow, " Something seems off"))
  h.eq(crow:sub(crcol + 1), "L43 · SubQ Savant ")
end

function T.place_below_flips_above_and_avoids_selection_and_statusline()
  local config = require("piwright.config")
  config.setup({ border = "none" })
  local buf = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 30 do
    lines[i] = "line " .. i
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  local win = vim.api.nvim_get_current_win()
  local orig_buf = vim.api.nvim_win_get_buf(win)
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.cmd("redraw")

  local ok, err = pcall(function()
    local info = vim.fn.getwininfo(win)[1]
    local win_h = info.height

    local below = layout.place(win, 2, 4, 6)
    h.eq(below.row, 4)
    h.eq(below.height, 6)
    h.ok(below.row + below.height <= win_h, "must not overlap statusline")

    local s = math.max(5, win_h - 3)
    local e = math.min(win_h, s + 2)
    local above = layout.place(win, s, e, 6)
    h.ok(above.row >= 0, "flipped float must stay in window")
    h.ok(above.row + above.height <= s - info.topline, "flipped float must not cover selected lines")
    h.ok(above.row + above.height <= win_h, "flipped float must not overlap statusline")

    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { string.rep("x", vim.api.nvim_win_get_width(win) + 20) })
    vim.wo[win].wrap = true
    vim.cmd("redraw")
    local base_row = info.winrow + (info.winbar or 0)
    local sp_end = vim.fn.screenpos(win, 4, #lines[4])
    local wrapped_below = layout.place(win, 3, 4, 6)
    h.ok(wrapped_below.row >= sp_end.row - base_row + 1, "wrapped lines above must not cause float to cover s..e")
  end)

  if vim.api.nvim_buf_is_valid(orig_buf) then
    vim.api.nvim_win_set_buf(win, orig_buf)
  end
  vim.api.nvim_buf_delete(buf, { force = true })
  config.setup()
  if not ok then
    error(err)
  end
end

return T
