local config = require("piwright.config")

local M = {}

local NS = vim.api.nvim_create_namespace("piwright_coach_float")
local KEYS_LINE = "n hint   s mark solved   d dismiss   q close"

local active_win = nil

local function wrap_text(text, max_width)
  local out = {}
  for _, para in ipairs(vim.split(text or "", "\n", { plain = true })) do
    if para == "" then
      out[#out + 1] = ""
    else
      local line = ""
      for word in para:gmatch("%S+") do
        if line == "" then
          line = word
        elseif #line + 1 + #word <= max_width then
          line = line .. " " .. word
        else
          out[#out + 1] = line
          line = word
        end
      end
      if line ~= "" then
        out[#out + 1] = line
      end
    end
  end
  return out
end

function M.close()
  if active_win and vim.api.nvim_win_is_valid(active_win) then
    pcall(vim.api.nvim_win_close, active_win, true)
  end
  active_win = nil
end

function M.lines(item)
  local lnum = item.line or 1
  local out = {}

  if item.status == "still_off" then
    local stamp = os.date("%H:%M", item.rechecked or os.time())
    out[#out + 1] = string.format("L%d · re-checked %s", lnum, stamp)
    out[#out + 1] = ""
    out[#out + 1] = "What still looks off"
    for _, line in ipairs(wrap_text(item.still_off or "", 56)) do
      out[#out + 1] = line
    end
    out[#out + 1] = ""
    out[#out + 1] = "What I expected"
    for _, line in ipairs(wrap_text(item.expected or "", 56)) do
      out[#out + 1] = line
    end
  else
    out[#out + 1] = string.format("L%d · %s", lnum, config.options.model_name or "SubQ Savant")
    out[#out + 1] = ""
    for _, line in ipairs(wrap_text(item.explanation or "", 56)) do
      out[#out + 1] = line
    end

    local has_docs = (item.docs_source and item.docs_source ~= "")
      or (item.docs_quote and item.docs_quote ~= "")
      or (item.docs_url and item.docs_url ~= "")
    if has_docs then
      out[#out + 1] = ""
      if item.docs_source and item.docs_source ~= "" then
        out[#out + 1] = item.docs_source
      end
      if item.docs_quote and item.docs_quote ~= "" then
        for _, line in ipairs(wrap_text(item.docs_quote, 52)) do
          out[#out + 1] = "▎ " .. line
        end
      end
      if item.docs_url and item.docs_url ~= "" then
        out[#out + 1] = item.docs_url
      end
    end
  end

  out[#out + 1] = ""
  out[#out + 1] = KEYS_LINE
  return out
end

local function apply_highlights(buf, lines, item)
  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  local function hl_line(row, group)
    vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
      end_row = row,
      end_col = #(lines[row + 1] or ""),
      hl_group = group,
      hl_eol = true,
    })
  end

  for i, line in ipairs(lines) do
    local row = i - 1
    if i == 1 or i == #lines then
      hl_line(row, "PiwrightMuted")
    elseif line == "What still looks off" or line == "What I expected" then
      hl_line(row, "PiwrightWarn")
    elseif vim.startswith(line, "▎ ") then
      hl_line(row, "PiwrightDocs")
    elseif item.docs_source and item.docs_source ~= "" and line == item.docs_source then
      hl_line(row, "PiwrightDocsTag")
    elseif item.docs_url and item.docs_url ~= "" and line == item.docs_url then
      hl_line(row, "PiwrightMuted")
    end
  end
end

function M.open(item)
  if not item then
    return
  end
  M.close()

  local lines = M.lines(item)
  local title = item.status == "still_off" and (" " .. lines[1] .. " ") or " Something seems off "

  local width = vim.fn.strdisplaywidth(title) + 2
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line) + 2)
  end
  width = math.min(60, math.max(20, math.min(width, vim.o.columns - 2)))
  local height = math.min(#lines, math.max(1, vim.o.lines - 4))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "piwright"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  apply_highlights(buf, lines, item)
  vim.bo[buf].modifiable = false

  active_win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = config.options.border,
    title = title,
    title_pos = "left",
  })

  vim.wo[active_win].winhighlight =
    "NormalFloat:PiwrightFloat,FloatTitle:PiwrightFloatTitle,FloatFooter:PiwrightMuted"
  vim.wo[active_win].wrap = true
  vim.wo[active_win].linebreak = true

  local coach = require("piwright.coach")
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

  return active_win
end

return M
