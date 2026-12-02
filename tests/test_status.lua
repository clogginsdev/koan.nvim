local h = require("helpers")
local ask = require("piwright.ask")
local chat = require("piwright.chat")
local coach = require("piwright.coach")
local coach_float = require("piwright.coach_float")
local sidebar = require("piwright.sidebar")
local status = require("piwright.status")

local T = {}

function T.priority_chain_and_idle()
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "local b = 2", "return a + b" })

  local orig_active = ask.active
  local orig_current = chat.current
  coach.buffers[buf] = nil
  sidebar.close()
  chat.current = nil
  ask.active = function()
    return nil
  end

  local ok, err = pcall(function()
    h.eq(status.get(), "π <leader>pp coach")

    sidebar.open()
    h.eq(status.get(), "π coach open")

    local cstate = coach.state(buf)
    coach.add_issues(cstate, "/tmp/stat.lua", {
      {
        line = 2,
        short = "Something seems off here.",
        explanation = "Check line 2.",
        docs_source = "",
        docs_quote = "",
        docs_url = "",
      },
    }, { "local a = 1", "local b = 2", "return a + b" })
    coach.render(buf)
    h.eq(status.get(), "π ◆ 1 open")

    local fwin = coach_float.open(cstate.items[1])
    h.ok(fwin and vim.api.nvim_win_is_valid(fwin))
    h.eq(status.get(), "π ◆ 1 open")
    coach_float.close()

    local thread = chat.new_thread(buf, { mode = "ask" })
    thread.review_count = 3
    chat.current = thread
    h.eq(status.get(), "π review · 3 notes")

    thread.mode = "start"
    thread.steps.current = 2
    h.eq(status.get(), "π step 2")

    thread.mode = "stuck"
    thread.hints.level = 2
    h.eq(status.get(), "π hint 2/3")

    thread.scope_line = 43
    h.eq(status.get(), "π hint 2/3 · L43")

    thread.status = "streaming"
    h.eq(status.get(), "π asking…")

    ask.active = function()
      return { start_line = 34, end_line = 39, busy = false }
    end
    h.eq(status.get(), "π asking about L34–39")

    ask.active = function()
      return { start_line = 34, end_line = 39, busy = true }
    end
    h.ok(status.get():find("^π .+ streaming · L34–39$"))

    thread.status = "offline"
    h.eq(status.get(), "π offline · r retry")
  end)

  ask.active = orig_active
  coach_float.close()
  sidebar.close()
  chat.current = orig_current
  coach.buffers[buf] = nil
  vim.api.nvim_buf_delete(buf, { force = true })

  if not ok then
    error(err)
  end
end

function T.ask_active_tracks_open_float()
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "line 1", "line 2", "line 3" })
  vim.api.nvim_buf_set_mark(buf, "<", 1, 0, {})
  vim.api.nvim_buf_set_mark(buf, ">", 3, 0, {})

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    local active = ask.active()
    h.ok(active ~= nil)
    h.eq(active.start_line, 1)
    h.eq(active.end_line, 3)
    h.eq(active.busy, false)
    h.eq(status.get(), "π asking about L1–3")

    local float_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_close(float_win, true)
    h.eq(ask.active(), nil)
  end)

  vim.cmd("stopinsert")
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
  end
  vim.api.nvim_buf_delete(buf, { force = true })

  if not ok then
    error(err)
  end
end

return T
