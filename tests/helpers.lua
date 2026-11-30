local M = {}

function M.eq(a, b, msg)
  if not vim.deep_equal(a, b) then
    local prefix = msg and (msg .. ": ") or ""
    error(prefix .. "expected " .. vim.inspect(b) .. ", got " .. vim.inspect(a), 2)
  end
end

function M.ok(v, msg)
  if not v then
    error(msg or "expected truthy value", 2)
  end
end

return M
