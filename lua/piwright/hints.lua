local M = {}

M.NAMES = { "question", "concept", "where to look" }

function M.new()
  return { level = 1 }
end

function M.next(state)
  state.level = math.min(3, state.level + 1)
  return state.level
end

function M.back(state)
  state.level = math.max(1, state.level - 1)
  return state.level
end

function M.is_locked(state, n)
  return n > state.level
end

function M.label(n)
  return string.format("Hint %d/3", n)
end

function M.bar(n)
  local filled = math.max(0, math.min(3, n))
  return string.rep("■", filled) .. string.rep("□", 3 - filled)
end

function M.header(state, n)
  local text = M.label(n) .. " · " .. M.NAMES[n]
  if M.is_locked(state, n) then
    text = text .. " · locked"
  end
  return text
end

return M
