local h = require("helpers")
local quickfix = require("piwright.quickfix")

local T = {}

function T.items_shape()
  local notes = {
    { line = 12, title = "Check boundary condition" },
    { line = 42, title = "Unused return value" },
  }

  local got = quickfix.items(7, notes)
  h.eq(got, {
    { bufnr = 7, lnum = 12, col = 1, text = "piwright: Check boundary condition", type = "W" },
    { bufnr = 7, lnum = 42, col = 1, text = "piwright: Unused return value", type = "W" },
  })
end

function T.set_updates_quickfix_list()
  local buf = vim.api.nvim_create_buf(false, true)
  local items = quickfix.items(buf, {
    { line = 3, title = "Verify error path" },
  })

  quickfix.set("Piwright Review", items)
  local qf = vim.fn.getqflist({ title = 1, items = 1 })
  h.eq(qf.title, "Piwright Review")
  h.eq(#qf.items, 1)
  h.eq(qf.items[1].lnum, 3)
  h.eq(qf.items[1].text, "piwright: Verify error path")
  h.eq(qf.items[1].type, "W")

  vim.api.nvim_buf_delete(buf, { force = true })
end

return T
