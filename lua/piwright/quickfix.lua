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
  local action = vim.fn.getqflist({ title = 0 }).title == title and "r" or " "
  vim.fn.setqflist({}, action, { title = title, items = items })
end

return M
