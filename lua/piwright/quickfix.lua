local M = {}

function M.items(bufnr, notes)
  local list = {}
  for _, note in ipairs(notes or {}) do
    list[#list + 1] = {
      bufnr = bufnr,
      lnum = note.line,
      col = 1,
      text = "piwright: " .. (note.title or ""),
      type = "W",
    }
  end
  return list
end

function M.set(title, items)
  vim.fn.setqflist({}, " ", { title = title, items = items })
end

return M
