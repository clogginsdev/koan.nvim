local chat = require("koan.chat")
local config = require("koan.config")
local guard = require("koan.guard")
local prompts = require("koan.prompts")
local quickfix = require("koan.quickfix")
local requests = require("koan.request")
local search = require("koan.search")
local sidebar = require("koan.sidebar")

local M = {}

M.NS = vim.api.nvim_create_namespace("koan_coach")
local AUGROUP = vim.api.nvim_create_augroup("koan_coach", { clear = true })

M.buffers = {}
M.dismissed = {}

local attached = {}

M.SCAN_SCHEMA = {
  type = "object",
  properties = {
    issues = {
      type = "array",
      items = {
        type = "object",
        properties = {
          line = { type = "integer" },
          short = { type = "string" },
          explanation = { type = "string" },
          docs_source = { type = "string" },
          docs_quote = { type = "string" },
          docs_url = { type = "string" },
        },
        required = { "line", "short", "explanation", "docs_source", "docs_quote", "docs_url" },
        additionalProperties = false,
      },
    },
  },
  required = { "issues" },
  additionalProperties = false,
}

M.SOLVE_SCHEMA = {
  type = "object",
  properties = {
    solved = { type = "boolean" },
    still_off = { type = "string" },
    expected = { type = "string" },
  },
  required = { "solved", "still_off", "expected" },
  additionalProperties = false,
}

local function item_line(item)
  if item.bufnr and item.mark and vim.api.nvim_buf_is_valid(item.bufnr) then
    local pos = vim.api.nvim_buf_get_extmark_by_id(item.bufnr, M.NS, item.mark, {})
    if pos and #pos >= 1 then
      return pos[1] + 1
    end
  end
  return item.line or 1
end

local function remove_item(bufnr, target)
  local state = M.buffers[bufnr]
  if not state then
    return
  end
  local kept = {}
  for _, item in ipairs(state.items or {}) do
    if item ~= target then
      kept[#kept + 1] = item
    end
  end
  state.items = kept
end

local function count_open(state)
  local n = 0
  for _, item in ipairs((state and state.items) or {}) do
    if item.status ~= "solved" then
      n = n + 1
    end
  end
  return n
end

function M.state(bufnr)
  local s = M.buffers[bufnr]
  if not s then
    s = { saves = 0, snapshot = nil, items = {}, next_id = 1 }
    M.buffers[bufnr] = s
  end
  return s
end

function M.should_scan(saves, every)
  every = every or 1
  return every <= 1 or saves % every == 0
end

function M.changed_lines(old_text, new_text, pending)
  new_text = new_text or ""
  if old_text == nil then
    if new_text == "" then
      return {}
    end
    local lines = vim.split(new_text, "\n", { plain = true })
    local out = {}
    for i = 1, #lines do
      out[i] = i
    end
    return out
  end

  local hunks = vim.diff(old_text, new_text, { result_type = "indices" })
  local seen = {}
  local out = {}
  local function add(lnum)
    if not seen[lnum] then
      seen[lnum] = true
      out[#out + 1] = lnum
    end
  end

  for _, hunk in ipairs(hunks or {}) do
    local b_start, b_count = hunk[3], hunk[4]
    if b_count == 0 then
      add(math.max(1, b_start))
    else
      for lnum = b_start, b_start + b_count - 1 do
        add(lnum)
      end
    end
  end

  table.sort(out)
  -- Pending numbers belong to the old snapshot. Carry only unchanged rows
  -- across the diff; replacements already appear in the fresh edits above.
  local index, offset = 1, 0
  for _, line in ipairs(pending or {}) do
    local hunk = hunks[index]
    while hunk and hunk[1] + math.max(1, hunk[2]) <= line do
      offset = offset + hunk[4] - hunk[2]
      index = index + 1
      hunk = hunks[index]
    end
    if not hunk or hunk[2] == 0 or line < hunk[1] then
      add(line + offset)
    end
  end
  return out
end

function M.key(file, line_text)
  return (file or "") .. "\0" .. vim.trim(line_text or "")
end

function M.visible(items, max)
  local sorted = {}
  for _, item in ipairs(items or {}) do
    sorted[#sorted + 1] = item
  end
  table.sort(sorted, function(a, b)
    local la = item_line(a)
    local lb = item_line(b)
    if la ~= lb then
      return la < lb
    end
    return (a.id or 0) < (b.id or 0)
  end)

  local limit = max or (config.options.review and config.options.review.max_visible) or 3
  local out = {}
  for i = 1, math.min(limit, #sorted) do
    out[i] = sorted[i]
  end
  return out
end

function M.summary(bufnr)
  local state = M.buffers[bufnr]
  if not state then
    return nil
  end
  local active = {}
  for _, item in ipairs(state.items or {}) do
    if item.status ~= "solved" then
      active[#active + 1] = item
    end
  end
  if #active == 0 then
    return nil
  end

  table.sort(active, function(a, b)
    return item_line(a) < item_line(b)
  end)

  local text = string.format("◆ %d open", #active)
  for _, item in ipairs(active) do
    if item.status == "stale" then
      text = text .. string.format(" · L%d stale", item_line(item))
      break
    end
  end
  return text
end

function M.add_issues(state, file, issues, lines)
  state.items = state.items or {}
  state.next_id = state.next_id or 1

  local occupied = {}
  for _, item in ipairs(state.items) do
    if item.status ~= "solved" then
      occupied[item_line(item)] = true
    end
  end

  local added = 0
  for _, issue in ipairs(issues or {}) do
    local lnum = tonumber(issue.line)
    if lnum and lnum >= 1 and (not lines or #lines == 0 or lnum <= #lines) then
      local line_text = (lines and lines[lnum]) or ""
      local short = issue.short or "Something seems off here."
      local k = M.key(file, line_text)
      if not M.dismissed[k] and not occupied[lnum] then
        local id = state.next_id
        state.next_id = id + 1
        state.items[#state.items + 1] = {
          id = id,
          bufnr = state.bufnr,
          file = file,
          line = lnum,
          line_text = line_text,
          short = short,
          explanation = issue.explanation or "",
          docs_source = issue.docs_source or "",
          docs_quote = issue.docs_quote or "",
          docs_url = issue.docs_url or "",
          status = "open",
          mark = nil,
        }
        occupied[lnum] = true
        added = added + 1
      end
    end
  end
  return added
end

function M.render(bufnr, opts)
  opts = opts or {}
  local state = M.buffers[bufnr]
  if not state or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local active = {}
  for _, item in ipairs(state.items or {}) do
    item.bufnr = bufnr
    local row = item_line(item) - 1
    row = math.max(0, math.min(math.max(0, line_count - 1), row))
    item.line = row + 1
    if not item.mark then
      item.mark = vim.api.nvim_buf_set_extmark(bufnr, M.NS, row, 0, {
        right_gravity = false,
      })
    end
    if item.status ~= "solved" then
      active[#active + 1] = item
    end
  end

  local vis_list = M.visible(active, config.options.review.max_visible)
  local vis_set = {}
  for _, item in ipairs(vis_list) do
    vis_set[item] = true
  end

  local cursor_line = nil
  if vim.api.nvim_get_current_buf() == bufnr and not require("koan.coach_float").is_open(bufnr) then
    cursor_line = vim.api.nvim_win_get_cursor(0)[1]
  end

  for _, item in ipairs(state.items or {}) do
    local row = item.line - 1
    if item.status == "solved" then
      local hl = item.fade_hl or "KoanSolved"
      vim.api.nvim_buf_set_extmark(bufnr, M.NS, row, 0, {
        id = item.mark,
        right_gravity = false,
        virt_text = {
          { "✓ ", hl },
          { "Looks right now. Comment removed.", hl },
        },
        virt_text_pos = "eol",
        sign_text = "✓",
        sign_hl_group = hl,
      })
    elseif vis_set[item] then
      local virt_text
      local sign_text = "◆"
      if item.status == "stale" then
        sign_text = "◇"
        virt_text = {
          { "◇ ", "KoanGhostSign" },
          { "line changed · re-checks on save", "KoanGhostStale" },
        }
      elseif item.status == "still_off" then
        virt_text = {
          { "◆ ", "KoanGhostSign" },
          { "Still off after re-check.", "KoanGhost" },
        }
      else
        virt_text = {
          { "◆ ", "KoanGhostSign" },
          { item.short, "KoanGhost" },
        }
      end
      if cursor_line == item.line then
        virt_text[#virt_text + 1] = { "  <leader>pw why", "KoanGhostStale" }
      end
      vim.api.nvim_buf_set_extmark(bufnr, M.NS, row, 0, {
        id = item.mark,
        right_gravity = false,
        virt_text = virt_text,
        virt_text_pos = "eol",
        sign_text = sign_text,
        sign_hl_group = "KoanGhostSign",
      })
    else
      vim.api.nvim_buf_set_extmark(bufnr, M.NS, row, 0, {
        id = item.mark,
        right_gravity = false,
      })
    end
  end

  if not opts.skip_quickfix then
    table.sort(active, function(a, b)
      return a.line < b.line
    end)
    local notes = {}
    for _, item in ipairs(active) do
      notes[#notes + 1] = {
        line = item.line,
        title = item.status == "still_off" and "Still off after re-check." or item.short,
      }
    end
    quickfix.set("Koan coach", quickfix.items(bufnr, notes))
  end
end

local function ranges(lines)
  local out, i = {}, 1
  while i <= #lines do
    local first = lines[i]
    while lines[i + 1] == lines[i] + 1 do
      i = i + 1
    end
    out[#out + 1] = first == lines[i] and tostring(first) or first .. "-" .. lines[i]
    i = i + 1
    if #out == 32 and i <= #lines then
      return nil
    end
  end
  return table.concat(out, ", ")
end

function M.on_save(bufnr)
  if not bufnr or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end

  local s = M.state(bufnr)
  s.bufnr = bufnr
  s.saves = s.saves + 1
  if not M.should_scan(s.saves, config.options.review.every_nth_save) then
    return
  end

  requests.cancel(s)
  local selected = chat.current
  local ctx = prompts.snapshot(bufnr)
  local current_lines, current_text = ctx.lines, ctx.text
  local whole = s.snapshot == nil

  local scanned_set = {}
  local scan_lines = {}
  local function add_line(lnum)
    if lnum >= 1 and lnum <= #current_lines and not scanned_set[lnum] then
      scanned_set[lnum] = true
      scan_lines[#scan_lines + 1] = lnum
    end
  end

  if not whole then
    for _, lnum in ipairs(M.changed_lines(s.snapshot, current_text, s.pending)) do
      add_line(lnum)
    end
  end
  for _, item in ipairs(s.items) do
    if item.status == "stale" then
      add_line(item_line(item))
    end
  end

  local function advance(count)
    s.snapshot = current_text
    s.pending = vim.list_slice(scan_lines, count + 1)
    table.sort(s.pending)
    s.batch_limit = nil
  end

  if (whole and current_text == "") or (not whole and #scan_lines == 0) then
    advance(#scan_lines)
    return
  end

  local file, filetype = ctx.path, ctx.filetype
  local scope = "whole file"
  if not whole then
    ctx.changed = s.batch_limit and vim.list_slice(scan_lines, 1, s.batch_limit) or scan_lines
    local compact = ranges(ctx.changed)
    ctx.changed_only = not compact or s.batch_limit ~= nil
    scope = compact and "lines " .. compact .. " (only those shown)" or "only the numbered changed lines in the excerpt"
    if config.options.guard.enabled then
      local bytes = guard.file_budget("")
      -- Reserve the configured reply size, or half the space on small guards.
      ctx.file_budget = math.max(bytes - config.options.provider.max_tokens * 4, math.floor(bytes / 2))
    end
  end
  ctx.question = "Coach review. Only review the supplied source: "
    .. scope
    .. ". Flag at most 5 real problems (bugs, wrong logic, misuse of an API). "
    .. "For each: line, short (one quiet sentence like 'Something seems off here.' or 'Look again at this comparison.' or 'What will callers see here?', max 40 chars), "
    .. "explanation (a guiding question or the concept, never the fix, never code), "
    .. "docs_source (official docs or MDN first, e.g. 'MDN · Greater than (>)'), "
    .. "docs_quote (a short quote from those docs), docs_url. Return an empty list when nothing is wrong."

  local opts = prompts.json_opts("koan_coach", M.SCAN_SCHEMA)
  local messages, source = prompts.messages(ctx, opts)
  if not messages and ctx.file_budget then
    -- A single long line may still fit with a shorter reply.
    ctx.changed, ctx.changed_only = { scan_lines[1] }, true
    ctx.file_budget = guard.file_budget('{"issues":[]}')
    messages, source = prompts.messages(ctx, opts)
  end
  if not messages then
    -- A single oversized line must not pin every later diff to this save.
    advance(1)
    vim.notify("koan: skipped save review. " .. source, vim.log.levels.WARN)
    return
  end
  if ctx.changed then
    for i = #ctx.changed + 1, #scan_lines do
      scanned_set[scan_lines[i]] = nil
    end
  end

  local request = requests.begin(s, function()
    return M.buffers[bufnr] == s and vim.api.nvim_buf_is_loaded(bufnr)
      and vim.api.nvim_buf_get_changedtick(bufnr) == ctx.tick and vim.api.nvim_buf_get_name(bufnr) == file
  end)

  local function finish_scan(verified_issues)
    if not request.active() then
      return
    end
    request.finish()

    local kept = {}
    for _, item in ipairs(s.items) do
      if item.status == "stale" and (whole or scanned_set[item_line(item)]) then
        if item.mark then
          pcall(vim.api.nvim_buf_del_extmark, bufnr, M.NS, item.mark)
        end
      else
        kept[#kept + 1] = item
      end
    end
    s.items = kept

    M.add_issues(s, file, verified_issues, current_lines)
    advance(whole and #scan_lines or #ctx.changed)
    local background = chat.current ~= selected or (sidebar.is_open() and selected and selected.bufnr ~= bufnr)
    M.render(bufnr, { skip_quickfix = background })

    local open_count = count_open(s)
    if open_count > 0 then
      if sidebar.is_open() and not background and selected and not selected.read_only then
        local open_items = {}
        for _, item in ipairs(s.items or {}) do
          if item.status ~= "solved" then
            open_items[#open_items + 1] = {
              line = item_line(item),
              short = item.status == "still_off" and "Still off after re-check." or item.short,
            }
          end
        end
        table.sort(open_items, function(a, b)
          return a.line < b.line
        end)
        selected.turns[#selected.turns + 1] = {
          role = "assistant",
          kind = "coach",
          content = string.format(
            "on save · %s\nI checked what changed since the last scan. %d spots seem off. They're marked in your code as dim comments; nothing in the file was touched.",
            os.date("%H:%M"),
            open_count
          ),
          items = open_items,
          time = os.time(),
        }
        sidebar.refresh(selected)
      end
      vim.notify(
        string.format("π coach review: %d open · ]q next · :copen list", open_count),
        vim.log.levels.INFO
      )
    end
  end

  local thread = { bufnr = bufnr, file = file, _request = request }
  chat.checked_json(thread, messages, "koan_coach", M.SCAN_SCHEMA, function(err, result)
    if not request.active() then
      request.finish()
      return
    end
    if err then
      request.finish()
      if err == guard.CONTEXT_TOO_SMALL then
        if ctx.changed and #ctx.changed > 1 then
          advance(0)
          s.batch_limit = math.floor(#ctx.changed / 2)
          vim.notify("koan: guard limit exceeded. Retrying fewer lines on the next scan.", vim.log.levels.WARN)
        else
          advance(1)
          vim.notify("koan: skipped save review. Guard context too small.", vim.log.levels.WARN)
        end
      end
      return
    end

    local issues = result.issues or {}
    if #issues == 0 then
      finish_scan({})
      return
    end

    local verified = {}
    local remaining = #issues
    local finished = false
    for i, issue in ipairs(issues) do
      local copy = vim.deepcopy(issue)
      local source = vim.trim(copy.docs_source or "")
      local short = vim.trim(copy.short or "")
      local topic = source ~= "" and source or short
      local model_url = vim.trim(copy.docs_url or "")
      request.track(search.lookup({
        topic = topic,
        filetype = filetype,
        url = model_url ~= "" and model_url or nil,
        title = source ~= "" and source or nil,
      }, function(hit)
        if not request.active() then
          return
        end
        if hit and hit.url then
          copy.docs_url = hit.url
          if source == "" and hit.title and hit.title ~= "" then
            copy.docs_source = hit.title
          end
          if vim.trim(copy.docs_quote or "") == "" and hit.highlight and hit.highlight ~= "" then
            copy.docs_quote = hit.highlight
          end
        else
          copy.docs_url = ""
        end
        verified[i] = copy
        remaining = remaining - 1
        if remaining == 0 and not finished then
          finished = true
          finish_scan(verified)
        end
      end))
    end
  end, source)
end

function M.on_change(bufnr)
  local state = M.buffers[bufnr]
  if state and state._request and not state._request.active() then
    requests.cancel(state)
  end
  if not state or #(state.items or {}) == 0 or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local changed = false
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, item in ipairs(state.items) do
    if item.status == "open" or item.status == "still_off" then
      local lnum = item_line(item)
      if lnum >= 1 and lnum <= line_count then
        local current_line = vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1] or ""
        if current_line ~= item.line_text then
          item.status = "stale"
          changed = true
        end
      else
        item.status = "stale"
        changed = true
      end
    end
  end

  if changed then
    M.render(bufnr)
  end
end

function M.item_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local state = M.buffers[bufnr]
  if not state then
    return nil
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  for _, item in ipairs(state.items or {}) do
    if item.status ~= "solved" and item_line(item) == lnum then
      return item
    end
  end
  return nil
end

function M.dismiss(item)
  if not item then
    return
  end
  requests.cancel(item)
  local bufnr = item.bufnr or vim.api.nvim_get_current_buf()
  local file = item.file or (vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_name(bufnr) or "")
  local lnum = item_line(item)

  M.dismissed[M.key(file, item.line_text)] = true
  if item.mark and vim.api.nvim_buf_is_valid(bufnr) then
    pcall(vim.api.nvim_buf_del_extmark, bufnr, M.NS, item.mark)
  end
  remove_item(bufnr, item)
  M.render(bufnr)

  if vim.api.nvim_buf_is_valid(bufnr) then
    local max_row = math.max(0, vim.api.nvim_buf_line_count(bufnr) - 1)
    local row = math.max(0, math.min(max_row, lnum - 1))
    local dismiss_mark = vim.api.nvim_buf_set_extmark(bufnr, M.NS, row, 0, {
      right_gravity = false,
      virt_text = {
        { "– Dismissed. Won't flag this again this session.", "KoanGhostStale" },
      },
      virt_text_pos = "eol",
      sign_text = "·",
      sign_hl_group = "KoanGhostStale",
    })
    vim.defer_fn(function()
      if vim.api.nvim_buf_is_valid(bufnr) then
        pcall(vim.api.nvim_buf_del_extmark, bufnr, M.NS, dismiss_mark)
      end
    end, 1500)
  end

  local remaining = count_open(M.buffers[bufnr])
  vim.notify(
    string.format("π Dismissed L%d. Won't flag this again this session.   %d open", lnum, remaining),
    vim.log.levels.INFO
  )
end

function M.solve(item)
  if not item then
    return
  end
  local bufnr = item.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local lnum = item_line(item)
  local ctx = prompts.snapshot(bufnr)
  local current_line = ctx.lines[lnum] or ""
  local file = ctx.path
  local question = string.format(
    "Re-check only line %d: %s. The earlier note was: %s. Is it fixed now? Answer solved (boolean), still_off (what still looks off, no code), expected (the behavior you expected, no code).",
    lnum,
    current_line,
    item.explanation or ""
  )

  ctx.changed = { lnum }
  ctx.question = question
  local messages, source = prompts.messages(ctx, prompts.json_opts("koan_solve", M.SOLVE_SCHEMA))

  local selected = chat.current
  local request = requests.begin(item, function()
    return vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_changedtick(bufnr) == ctx.tick
      and vim.api.nvim_buf_get_name(bufnr) == file
  end)
  local thread = { bufnr = bufnr, file = file, _request = request }
  chat.checked_json(thread, messages, "koan_solve", M.SOLVE_SCHEMA, function(err, res)
    if not request.active() then
      return
    end
    request.finish()
    if err then
      vim.notify("π couldn't re-check right now", vim.log.levels.WARN)
      return
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end

    local background = chat.current ~= selected
    if res.solved then
      item.status = "solved"
      item.fade_hl = "KoanSolved"
      M.render(bufnr, { skip_quickfix = background })
      local remaining = count_open(M.buffers[bufnr])
      vim.notify(
        string.format("π L%d re-checked: solved ✓  %d open · ]q next", lnum, remaining),
        vim.log.levels.INFO
      )

      vim.defer_fn(function()
        if vim.api.nvim_buf_is_valid(bufnr) and item.status == "solved" then
          item.fade_hl = "KoanGhost"
          M.render(bufnr, { skip_quickfix = true })
        end
      end, 500)

      vim.defer_fn(function()
        if vim.api.nvim_buf_is_valid(bufnr) and item.status == "solved" then
          item.fade_hl = "KoanGhostStale"
          M.render(bufnr, { skip_quickfix = true })
        end
      end, 1000)

      vim.defer_fn(function()
        if item.mark and vim.api.nvim_buf_is_valid(bufnr) then
          pcall(vim.api.nvim_buf_del_extmark, bufnr, M.NS, item.mark)
        end
        remove_item(bufnr, item)
        if vim.api.nvim_buf_is_valid(bufnr) then
          M.render(bufnr, { skip_quickfix = true })
        end
      end, 1500)
    else
      item.status = "still_off"
      item.still_off = res.still_off or ""
      item.expected = res.expected or ""
      item.rechecked = os.time()
      item.line_text = current_line
      if not background then
        require("koan.coach_float").open(item)
      end
      M.render(bufnr, { skip_quickfix = background })
      vim.notify(string.format("π L%d re-checked: still off", lnum), vim.log.levels.INFO)
    end
  end, source)
end

function M.hint(item)
  if not item then
    return
  end
  local bufnr = item.bufnr or vim.api.nvim_get_current_buf()
  local lnum = item_line(item)
  local line_text = (vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1])
    or item.line_text
    or ""

  local thread = chat.new_thread(bufnr, {
    source = "sidebar",
    mode = "stuck",
    scope_line = lnum,
    selection = { start_line = lnum, end_line = lnum, lines = { line_text } },
  })
  thread.turns[#thread.turns + 1] = {
    role = "assistant",
    kind = "coach_scope",
    content = string.format("L%d  %s", lnum, item.short or ""),
    line = lnum,
    short = item.short or "",
    code = line_text,
    time = os.time(),
  }
  sidebar.open()
  sidebar.render(thread)
  chat.send(
    thread,
    string.format("Something seems off on line %d: %s", lnum, item.explanation or ""),
    sidebar.refresh,
    { hidden = true }
  )
end

function M.attach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if attached[bufnr] then
    return
  end
  if vim.bo[bufnr].buftype ~= "" or vim.bo[bufnr].filetype == "koan" then
    return
  end

  attached[bufnr] = true

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = AUGROUP,
    buffer = bufnr,
    callback = function()
      M.on_save(bufnr)
    end,
  })

  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = AUGROUP,
    buffer = bufnr,
    callback = function()
      M.on_change(bufnr)
    end,
  })

  vim.api.nvim_create_autocmd("CursorMoved", {
    group = AUGROUP,
    buffer = bufnr,
    callback = function()
      local state = M.buffers[bufnr]
      if state and #(state.items or {}) > 0 then
        M.render(bufnr, { skip_quickfix = true })
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = AUGROUP,
    buffer = bufnr,
    once = true,
    callback = function()
      if M.buffers[bufnr] then
        requests.cancel(M.buffers[bufnr])
      end
      M.buffers[bufnr] = nil
      attached[bufnr] = nil
    end,
  })
end

return M
