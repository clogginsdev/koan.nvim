local M = {}

function M.new()
  return { items = {}, current = 1 }
end

function M.add(state, list)
  for _, item in ipairs(list) do
    state.items[#state.items + 1] = item
  end
end

function M.next(state)
  if state.current + 1 > #state.items then
    state.current = #state.items + 1
    return "need_more"
  end
  state.current = state.current + 1
  return "ok"
end

function M.back(state)
  state.current = math.max(1, state.current - 1)
  return state.current
end

function M.shown(state)
  return #state.items
end

return M
