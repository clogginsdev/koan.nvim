local config = require("piwright.config")
local hints = require("piwright.hints")
local layout = require("piwright.layout")

local M = {}

local WORDS = { "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" }

local function count_word(n)
  return WORDS[n] or tostring(n)
end

local function ordinal(n)
  local mod100 = n % 100
  if mod100 >= 11 and mod100 <= 13 then
    return tostring(n) .. "th"
  end
  local mod10 = n % 10
  if mod10 == 1 then
    return tostring(n) .. "st"
  elseif mod10 == 2 then
    return tostring(n) .. "nd"
  elseif mod10 == 3 then
    return tostring(n) .. "rd"
  end
  return tostring(n) .. "th"
end

local function new_builder(width)
  return {
    width = width,
    lines = {},
    highlights = {},
  }
end

local function add(b, text, hl_group)
  local row = #b.lines
  b.lines[row + 1] = text
  if hl_group then
    b.highlights[#b.highlights + 1] = {
      line = row,
      hl_group = hl_group,
      col_start = 0,
      col_end = -1,
    }
  end
  return row
end

local function add_hl(b, row, hl_group, col_start, col_end)
  b.highlights[#b.highlights + 1] = {
    line = row,
    hl_group = hl_group,
    col_start = col_start,
    col_end = col_end,
  }
end

local function add_line_hl(b, row, group)
  b.highlights[#b.highlights + 1] = {
    line = row,
    line_hl_group = group,
  }
end

local function add_parts(b, parts)
  local text = ""
  local spans = {}
  for _, part in ipairs(parts) do
    local start_col = #text
    text = text .. part[1]
    if part[2] then
      spans[#spans + 1] = { start_col, #text, part[2] }
    end
  end
  local row = add(b, text)
  for _, span in ipairs(spans) do
    add_hl(b, row, span[3], span[1], span[2])
  end
  return row
end

local function add_code_quote(b, lnum, code)
  local lnum_str = tostring(lnum)
  local raw = "▎ " .. lnum_str .. "  " .. (code or "")
  local text = layout.truncate(raw, b.width)
  local row = add(b, text)
  local bar_end = #"▎"
  local num_start = #"▎ "
  local num_end = num_start + #lnum_str
  local code_start = num_end + 2
  add_hl(b, row, "PiwrightTutor", 0, math.min(bar_end, #text))
  if #text > num_start then
    add_hl(b, row, "PiwrightMuted", num_start, math.min(num_end, #text))
  end
  if #text > code_start then
    add_hl(b, row, "PiwrightText", code_start, -1)
  end
end

local function add_selection(b, thread, sel)
  local tail = vim.fn.fnamemodify((thread and thread.file) or "", ":t")
  if tail == "" then
    tail = "[No Name]"
  end
  local left = string.format("%s:%d–%d", tail, sel.start_line, sel.end_line)
  local header = layout.split(left, "selection", b.width)
  add(b, header, "PiwrightMuted")
  for idx, line in ipairs(sel.lines or {}) do
    add_code_quote(b, (sel.start_line or 1) + idx - 1, line)
  end
end

local function add_empty_state(b, thread)
  local user_name = config.options.user_name
  local greeting
  if user_name and user_name ~= "" then
    greeting = "Hi "
      .. user_name
      .. ". I'm here to coach. You write the code; I'll help you think it through."
  else
    greeting = "Hi. I'm here to coach. You write the code; I'll help you think it through."
  end

  add(b, "tutor", "PiwrightTutor")
  add(b, greeting, "PiwrightText")
  add(b, "")
  add(b, "What do you need?", "PiwrightText")
  local menu = {
    { "1", "Getting started", "plan the first steps" },
    { "2", "I'm stuck", "hints, one level at a time" },
    { "3", "Review", "notes on what you wrote" },
  }
  local name_width = 0
  for _, entry in ipairs(menu) do
    name_width = math.max(name_width, vim.fn.strdisplaywidth(entry[2]))
  end
  for _, entry in ipairs(menu) do
    local pad = string.rep(" ", name_width - vim.fn.strdisplaywidth(entry[2]))
    add_parts(b, {
      { "  ", nil },
      { entry[1], "PiwrightTutor" },
      { "  ", nil },
      { entry[2], "PiwrightText" },
      { pad .. "  ", nil },
      { entry[3], "PiwrightMuted" },
    })
  end
  add(b, "")
  add(b, "Or select lines and press <leader>pa to ask about them.", "PiwrightMuted")

  if thread and thread.selection then
    add(b, "")
    add_selection(b, thread, thread.selection)
  end
end

local function add_offline(b)
  local model_name = config.options.model_name or "SubQ Savant"
  local timeout = config.options.timeout_seconds or 30
  local retry = config.options.retry_seconds or 20

  local r1 = add_parts(b, {
    { "✕", "PiwrightError" },
    { " Can't reach " .. model_name, "PiwrightText" },
  })
  add_line_hl(b, r1, "PiwrightErrorCard")

  local r2 = add(
    b,
    string.format("  No response after %d s. Your question is kept and", timeout),
    "PiwrightText"
  )
  add_line_hl(b, r2, "PiwrightErrorCard")

  local r3 = add(b, "  nothing in your buffer changed. Keep coding.", "PiwrightText")
  add_line_hl(b, r3, "PiwrightErrorCard")

  local r4 = add(b, "")
  add_line_hl(b, r4, "PiwrightErrorCard")

  local r5 = add_parts(b, {
    { "  ", nil },
    { "r", "PiwrightError" },
    { " retry   ", "PiwrightText" },
    { ":checkhealth piwright", "PiwrightMuted" },
  })
  add_line_hl(b, r5, "PiwrightErrorCard")

  add(b, "")
  add(
    b,
    "Coach review skips scans while offline. Comments already in your code stay put.",
    "PiwrightMuted"
  )
  add(b, "")
  add(
    b,
    string.format(
      'Retrying on its own in %d s. Model and endpoint are set in require("piwright").setup().',
      retry
    ),
    "PiwrightMuted"
  )
end

local function add_review(b, thread, turn)
  local stamp = os.date("%H:%M", turn.time or thread.created or os.time())
  local hline, hrcol = layout.split("tutor", "review · " .. stamp, b.width)
  local hrow = add(b, hline)
  add_hl(b, hrow, "PiwrightTutor", 0, #"tutor")
  add_hl(b, hrow, "PiwrightMuted", hrcol, -1)

  local res = turn.review
  if not res then
    for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
      add(b, line, "PiwrightText")
    end
    return
  end

  for _, line in ipairs(vim.split(res.intro or "", "\n", { plain = true })) do
    add(b, line, "PiwrightText")
  end
  add(b, "")

  for _, note in ipairs(res.notes or {}) do
    local ltag = string.format("L%d", note.line)
    local left = ltag .. "  " .. (note.title or "")
    local line, rcol = layout.split(left, "<CR> jump", b.width)
    local row = add(b, line)
    add_hl(b, row, "PiwrightWarnText", 0, #ltag)
    add_hl(b, row, "PiwrightText", #ltag + 2, #left)
    add_hl(b, row, "PiwrightMuted", rcol, -1)
    for _, eline in ipairs(vim.split(note.explanation or "", "\n", { plain = true })) do
      add(b, "     " .. eline, "PiwrightText")
    end
    add(b, "")
  end

  add_parts(b, {
    { "Good", "PiwrightSolved" },
    { "  " .. (res.good or ""), "PiwrightText" },
  })
  add(b, "")
  add_parts(b, {
    { "]q", "PiwrightTutor" },
    { " / ", "PiwrightMuted" },
    { "[q", "PiwrightTutor" },
    { " next / prev   ", "PiwrightMuted" },
    { "r", "PiwrightTutor" },
    { " re-review", "PiwrightMuted" },
  })
end

local function add_coach_note(b, thread, turn)
  local stamp = os.date("%H:%M", turn.time or thread.created or os.time())
  local hline, hrcol = layout.split("coach review", "on save · " .. stamp, b.width)
  local hrow = add(b, hline)
  add_hl(b, hrow, "PiwrightTutor", 0, #"coach review")
  add_hl(b, hrow, "PiwrightMuted", hrcol, -1)

  local items = turn.items
  if not items then
    for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
      add(b, line, "PiwrightText")
    end
    return
  end

  local sorted = {}
  for _, item in ipairs(items) do
    sorted[#sorted + 1] = item
  end
  table.sort(sorted, function(a, b_item)
    return (a.line or 0) < (b_item.line or 0)
  end)

  local n = #sorted
  local spot = n == 1 and "spot seems" or "spots seem"
  add(
    b,
    string.format(
      "I checked what changed since the last scan. %s %s off. They're marked in your code as dim comments; nothing in the file was touched.",
      count_word(n),
      spot
    ),
    "PiwrightText"
  )

  if n > 0 then
    add(b, "")
    for _, item in ipairs(sorted) do
      local ltag = string.format("L%d", item.line or 1)
      local left = "◆ " .. ltag .. "  " .. (item.short or "")
      local line, rcol = layout.split(left, "<CR> open", b.width)
      local row = add(b, line)
      add_hl(b, row, "PiwrightGhostSign", 0, #"◆")
      add_hl(b, row, "PiwrightMuted", #"◆ ", #"◆ " + #ltag)
      add_hl(b, row, "PiwrightText", #"◆ " + #ltag + 2, #left)
      add_hl(b, row, "PiwrightMuted", rcol, -1)
    end
  end

  add(b, "")
  add_parts(b, {
    { "]q", "PiwrightTutor" },
    { " / ", "PiwrightMuted" },
    { "[q", "PiwrightTutor" },
    { " step through   ", "PiwrightMuted" },
    { "<leader>pw", "PiwrightTutor" },
    { " why", "PiwrightMuted" },
  })
  add(b, "")
  local every = (config.options.review and config.options.review.every_nth_save) or 2
  local max_vis = (config.options.review and config.options.review.max_visible) or 3
  add(
    b,
    string.format(
      "Scans run on every %s save, changed lines only. At most %d comments show at once.",
      ordinal(every),
      max_vis
    ),
    "PiwrightMuted"
  )
end

local function add_coach_scope(b, thread, turn)
  local lnum = turn.line or (thread and thread.scope_line) or 1
  local hline, hrcol = layout.split("coach review", string.format("L%d only", lnum), b.width)
  local hrow = add(b, hline)
  add_hl(b, hrow, "PiwrightTutor", 0, #"coach review")
  add_hl(b, hrow, "PiwrightMuted", hrcol, -1)

  local ltag = string.format("L%d", lnum)
  add_parts(b, {
    { "◆", "PiwrightGhostSign" },
    { " ", nil },
    { ltag, "PiwrightMuted" },
    { "  " .. (turn.short or ""), "PiwrightText" },
  })
  add_code_quote(b, lnum, turn.code or "")
end

local function add_decline(b, turn)
  add(b, "tutor", "PiwrightTutor")
  local content_lines = vim.split(turn.content or "", "\n", { plain = true })
  for idx, line in ipairs(content_lines) do
    if idx == #content_lines then
      add(b, line, "PiwrightMuted")
    else
      local ks, ke = line:find("<leader>p%a")
      if ks then
        add_parts(b, {
          { line:sub(1, ks - 1), nil },
          { line:sub(ks, ke), "PiwrightTutor" },
          { line:sub(ke + 1), "PiwrightText" },
        })
      else
        add(b, line, "PiwrightText")
      end
    end
  end
end

local function add_user_turn(b, thread, turn, show_selection)
  add(b, "you", "PiwrightMuted")
  if show_selection and thread.selection then
    add_selection(b, thread, thread.selection)
  end
  for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
    add(b, line, "PiwrightUser")
  end
end

local function add_steps(b, thread)
  add(b, "")
  for idx, item in ipairs(thread.steps.items) do
    if idx > 1 then
      add(b, "")
    end
    local num = tostring(idx)
    local left = num .. "  " .. (item.title or "")
    if idx == thread.steps.current then
      local line, rcol = layout.split(left, "now", b.width)
      local row = add(b, line)
      add_hl(b, row, "PiwrightTutor", 0, #num)
      add_hl(b, row, "PiwrightText", #num + 2, #left)
      add_hl(b, row, "PiwrightTutor", rcol, -1)
    else
      local row = add(b, left)
      add_hl(b, row, "PiwrightTutor", 0, #num)
      add_hl(b, row, "PiwrightText", #num + 2, -1)
    end
    for _, qline in ipairs(vim.split(item.question or "", "\n", { plain = true })) do
      add(b, "     " .. qline, "PiwrightMuted")
    end
  end
  add(b, "")
  local fleft = "<leader>pn next step when ready"
  local fright = string.format("%d steps shown, more later", #thread.steps.items)
  local fline = layout.split(fleft, fright, b.width)
  local frow = add(b, fline)
  add_hl(b, frow, "PiwrightTutor", 0, #"<leader>pn")
  add_hl(b, frow, "PiwrightMuted", #"<leader>pn", -1)
end

local function add_hint_block(b, thread)
  add(b, "")
  local added_locked = false
  for n = 1, 3 do
    if hints.is_locked(thread.hints, n) then
      add(b, hints.header(thread.hints, n), "PiwrightMuted")
      added_locked = true
    end
  end
  if added_locked then
    add(b, "")
  end
  add_parts(b, {
    { "<leader>pn", "PiwrightTutor" },
    { " next hint   ", "PiwrightMuted" },
    { "<leader>pb", "PiwrightTutor" },
    { " back", "PiwrightMuted" },
  })
  if thread.scope_line then
    add_parts(b, {
      { "<leader>ps", "PiwrightTutor" },
      { " mark solved   ", "PiwrightMuted" },
      { "<leader>pd", "PiwrightTutor" },
      { " dismiss", "PiwrightMuted" },
    })
  end
end

local function add_tutor_turn(b, thread, turn, opts)
  local hint_level = opts.hint_level
  if hint_level and thread.hints then
    if hint_level == thread.hints.level then
      local left = hints.label(hint_level) .. "  " .. hints.bar(hint_level)
      local tag = thread.scope_line and string.format("scoped to L%d", thread.scope_line)
        or "I'm stuck"
      local hline, hrcol = layout.split(left, tag, b.width)
      local hrow = add(b, hline)
      add_hl(b, hrow, "PiwrightHint", 0, #left)
      add_hl(b, hrow, "PiwrightMuted", hrcol, -1)
      add(b, hints.NAMES[hint_level] or "", "PiwrightMuted")
    else
      add(b, hints.label(hint_level) .. "  " .. (hints.NAMES[hint_level] or ""), "PiwrightMuted")
    end
  elseif turn.kind == "steps" then
    local hline, hrcol = layout.split("tutor", "getting started", b.width)
    local hrow = add(b, hline)
    add_hl(b, hrow, "PiwrightTutor", 0, #"tutor")
    add_hl(b, hrow, "PiwrightMuted", hrcol, -1)
  else
    add(b, "tutor", "PiwrightTutor")
  end

  for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
    add(b, line, "PiwrightText")
  end

  if opts.show_steps and thread.steps and #thread.steps.items > 0 then
    add_steps(b, thread)
  end

  if opts.show_hint_footer then
    add_hint_block(b, thread)
  end
end

function M.build(thread, width)
  width = type(width) == "number" and width or 56
  local b = new_builder(width)

  local turns = thread and thread.turns or {}
  local has_visible_turns = false
  for _, turn in ipairs(turns) do
    if not turn.hidden then
      has_visible_turns = true
      break
    end
  end

  if not thread or (not has_visible_turns and (thread.status == nil or thread.status == "idle")) then
    add_empty_state(b, thread)
  elseif has_visible_turns then
    local last_assistant_idx = nil
    local last_steps_idx = nil
    local last_hint_idx = nil
    local has_explicit_hint = false

    for i, turn in ipairs(turns) do
      if not turn.hidden and turn.role == "assistant" then
        if turn.kind ~= "error" and turn.kind ~= "note" and turn.kind ~= "coach_scope" then
          last_assistant_idx = i
        end
        if turn.kind == "steps" then
          last_steps_idx = i
        end
        if turn.level then
          has_explicit_hint = true
          last_hint_idx = i
        end
      end
    end

    if not has_explicit_hint and thread.mode == "stuck" and last_assistant_idx then
      local t = turns[last_assistant_idx]
      if t.kind == nil then
        last_hint_idx = last_assistant_idx
      end
    end

    local show_hint_footer = last_hint_idx ~= nil
      and thread.hints ~= nil
      and not (last_assistant_idx and turns[last_assistant_idx].kind == "decline")

    local shown_selection = false
    for i, turn in ipairs(turns) do
      if not turn.hidden then
        if turn.kind == "error" then
          add_offline(b)
        elseif turn.kind == "note" then
          for _, line in ipairs(vim.split(turn.content or "", "\n", { plain = true })) do
            add(b, line, "PiwrightMuted")
          end
        elseif turn.kind == "coach" then
          add_coach_note(b, thread, turn)
        elseif turn.kind == "coach_scope" then
          shown_selection = true
          add_coach_scope(b, thread, turn)
        elseif turn.kind == "review" then
          add_review(b, thread, turn)
        elseif turn.kind == "decline" then
          add_decline(b, turn)
        elseif turn.role == "user" then
          local show_sel = thread.selection ~= nil and not shown_selection
          if show_sel then
            shown_selection = true
          end
          add_user_turn(b, thread, turn, show_sel)
        else
          local hint_level = turn.level
          if not hint_level and not has_explicit_hint and thread.mode == "stuck" and i == last_hint_idx then
            hint_level = thread.hints and thread.hints.level or nil
          end
          add_tutor_turn(b, thread, turn, {
            hint_level = hint_level,
            show_steps = turn.kind == "steps" and i == last_steps_idx,
            show_hint_footer = show_hint_footer and i == last_hint_idx,
          })
        end

        add(b, "")
      end
    end
  end

  if thread then
    if thread.status == "offline" then
      add_offline(b)
    elseif thread.status == "error" then
      add(b, "✕ " .. (thread.error or "Request failed"), "PiwrightError")
      add(b, "r retry   :checkhealth piwright", "PiwrightMuted")
    elseif thread.status == "thinking" or thread.status == "streaming" then
      add(b, "tutor", "PiwrightTutor")
      add(b, "▍", "PiwrightTutor")
    elseif thread.status == "stopped" then
      local last = turns[#turns]
      if not (last and last.kind == "note" and last.content == "stopped") then
        add(b, "stopped", "PiwrightMuted")
      end
    end
  end

  return b.lines, b.highlights
end

return M
