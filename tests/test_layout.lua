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

return T
