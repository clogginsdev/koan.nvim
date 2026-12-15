local M = {}

-- Standard braille spinner frames.
M.FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

function M.frame(index)
  local i = tonumber(index) or 1
  return M.FRAMES[((i - 1) % #M.FRAMES) + 1]
end

function M.text(status)
  if status == "streaming" then
    return "streaming..."
  end
  return "thinking..."
end

function M.parts(status, index)
  return {
    { M.frame(index), "KoanLoaderBright" },
    { " " .. M.text(status), "KoanMuted" },
  }
end

function M.line(status, index)
  return M.frame(index) .. " " .. M.text(status)
end

return M
