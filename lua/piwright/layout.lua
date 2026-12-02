local config = require("piwright.config")

local M = {}

function M.split(left, right, width)
  left = left or ""
  right = right or ""
  local lw = vim.fn.strdisplaywidth(left)
  local rw = vim.fn.strdisplaywidth(right)
  local gap = math.max(2, (width or 56) - lw - rw)
  return left .. string.rep(" ", gap) .. right, #left + gap
end

function M.title_row(title, subtitle, width)
  local left = " " .. (title or "")
  local right = (subtitle and subtitle ~= "") and (subtitle .. " ") or ""
  return M.split(left, right, width)
end

function M.truncate(text, width)
  text = text or ""
  if not width or width <= 0 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  local ell = "…"
  local ew = vim.fn.strdisplaywidth(ell)
  if width <= ew then
    return width == ew and ell or ""
  end

  local limit = width - ew
  local out = ""
  local count = vim.fn.strchars(text)
  for i = 0, count - 1 do
    local next_out = out .. vim.fn.strcharpart(text, i, 1)
    if vim.fn.strdisplaywidth(next_out) > limit then
      break
    end
    out = next_out
  end
  return out .. ell
end

function M.wrap(text, max_width)
  max_width = math.max(1, max_width or 56)
  local out = {}
  for _, para in ipairs(vim.split(text or "", "\n", { plain = true })) do
    if para == "" then
      out[#out + 1] = ""
    else
      local line = ""
      local line_w = 0
      for word in para:gmatch("%S+") do
        local word_w = vim.fn.strdisplaywidth(word)
        if line == "" then
          line = word
          line_w = word_w
        elseif line_w + 1 + word_w <= max_width then
          line = line .. " " .. word
          line_w = line_w + 1 + word_w
        else
          out[#out + 1] = line
          line = word
          line_w = word_w
        end
      end
      if line ~= "" then
        out[#out + 1] = line
      end
    end
  end
  return out
end

function M.place(win, s, e, height)
  local info = vim.fn.getwininfo(win)[1] or {}
  local topline = info.topline or 1
  local col = info.textoff or 0
  local win_height = info.height or vim.api.nvim_win_get_height(win)
  local border_h = config.options.border ~= "none" and 2 or 0

  local below_row = e - topline + 1
  local space_below = win_height - below_row - border_h
  if below_row >= 0 and space_below >= height then
    return { row = below_row, col = col, height = height }
  end

  local sel_top = s - topline
  local space_above = sel_top - border_h
  if space_above >= height then
    return { row = sel_top - height - border_h, col = col, height = height }
  end

  if space_above > space_below and space_above >= 1 then
    local h = math.max(1, math.min(height, space_above))
    return { row = sel_top - h - border_h, col = col, height = h }
  end

  local row = math.max(0, math.min(below_row, math.max(0, win_height - 1 - border_h)))
  local h = math.max(1, math.min(height, win_height - row - border_h))
  return { row = row, col = col, height = h }
end

return M
