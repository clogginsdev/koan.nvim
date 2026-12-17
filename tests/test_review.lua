local h = require("helpers")
local chat = require("koan.chat")
local config = require("koan.config")
local history = require("koan.history")
local quickfix = require("koan.quickfix")
local review = require("koan.review")
local sidebar = require("koan.sidebar")
local provider = require("koan.provider")

local T = {}

function T.lines_formats_review_notes_good_and_footer()
  local result = {
    intro = "A couple of spots are worth another look.",
    notes = {
      {
        line = 37,
        title = "Tokens can grow past capacity",
        explanation = "What bounds the token count after a long idle period?",
      },
      {
        line = 52,
        title = "Negative elapsed time",
        explanation = "What happens if the system clock steps backward?",
      },
    },
    good = "The state fields are small and easy to follow.",
  }

  local lines = review.lines(result)
  local text = table.concat(lines, "\n")

  h.eq(lines[1], "A couple of spots are worth another look.")
  h.ok(text:find("L37  Tokens can grow past capacity  <CR> jump", 1, true))
  h.ok(text:find("What bounds the token count after a long idle period?", 1, true))
  h.ok(text:find("L52  Negative elapsed time  <CR> jump", 1, true))
  h.ok(text:find("\nGood\nThe state fields are small and easy to follow.", 1, true))
  h.eq(lines[#lines], "]q / [q  next / prev   r re-review")
end

function T.quickfix_items_from_review_notes()
  local notes = {
    { line = 37, title = "Tokens can grow past capacity", explanation = "Check the cap." },
    { line = 52, title = "Negative elapsed time", explanation = "Check clock skew." },
  }

  local items = quickfix.items(9, notes)
  h.eq(#items, 2)
  h.eq(items[1], {
    bufnr = 9,
    lnum = 37,
    col = 1,
    text = "Tokens can grow past capacity",
    type = "W",
  })
  h.eq(items[2], {
    bufnr = 9,
    lnum = 52,
    col = 1,
    text = "Negative elapsed time",
    type = "W",
  })
end

function T.run_populates_thread_quickfix_and_retry()
  config.setup({ guard = { enabled = false } })
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local x = 1", "return x" })

  local orig_complete = provider.complete
  local orig_history_path = history.path
  local tmp_history = vim.fn.tempname()
  history.path = function()
    return tmp_history
  end
  local calls = 0
  provider.complete = function(_, _, cb)
    calls = calls + 1
    cb(
      nil,
      vim.json.encode({
        intro = "Quick look.",
        notes = {
          { line = 1, title = "Unused assumption", explanation = "Why start at 1?" },
        },
        good = "Clear return.",
      })
    )
  end

  local ok, err = pcall(function()
    local thread = review.run(buf)
    h.eq(calls, 1)
    h.eq(thread.status, "idle")
    h.eq(thread.review_count, 1)
    h.eq(type(thread.retry), "function")
    h.eq(#thread.turns, 1)
    h.eq(thread.turns[1].role, "assistant")
    h.eq(thread.turns[1].kind, "review")
    h.eq(thread.turns[1].review.intro, "Quick look.")

    local marks = vim.api.nvim_buf_get_extmarks(buf, review.NS, 0, -1, { details = true })
    h.eq(#marks, 1)
    h.eq(marks[1][2], 0)
    h.eq(vim.trim(marks[1][4].sign_text or ""), "●")
    h.eq(marks[1][4].sign_hl_group, "KoanWarnText")

    local qf = vim.fn.getqflist({ title = 1, items = 1 })
    h.eq(qf.title, "Koan review")
    h.eq(#qf.items, 1)
    h.eq(qf.items[1].lnum, 1)
    h.eq(qf.items[1].text, "Unused assumption")

    chat.retry(thread, sidebar.render)
    h.eq(calls, 2)

    local pending
    provider.complete = function(_, _, cb) pending = cb end
    local delayed = review.run(buf)
    local other = chat.new_thread(buf)
    sidebar.render(other)
    sidebar.focus_input()
    local input = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(input, 0, -1, false, { "draft" })
    local before = vim.fn.getqflist()
    pending(nil, vim.json.encode({ intro = "Later", notes = {}, good = "ok" }))
    h.eq(chat.current == other, true)
    h.eq(vim.api.nvim_buf_get_lines(input, 0, -1, false), { "draft" })
    h.eq(vim.fn.getqflist(), before)
    h.eq(delayed.turns[1].review.intro, "Later")
  end)

  provider.complete = orig_complete
  history.path = orig_history_path
  pcall(os.remove, tmp_history)
  sidebar.close()
  chat.current = nil
  config.setup()
  vim.api.nvim_buf_delete(buf, { force = true })

  if not ok then
    error(err)
  end
end

return T
