local M = {}

-- Plain ASCII frames so the loader renders the same in every terminal/font.
M.FRAMES = { "|", "/", "-", "\\" }

local CUBE_FRAMES = 4
local TOP_BLOCKS = { "#", "=", ":", "." }
local FRONT_BLOCKS = { ".", ":", "=", "#" }
local SIDE_BLOCKS = { "#", "=", ":", "." }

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

local function rotate_blocks(base, shift)
  local out = {}
  for k = 0, #base - 1 do
    out[#out + 1] = base[((k + shift) % #base) + 1]
  end
  return table.concat(out)
end

-- Small isometric ASCII cube with block patterns that shift around its faces.
function M.cube(index, status)
  local i = ((tonumber(index) or 1) - 1) % CUBE_FRAMES
  local top = rotate_blocks(TOP_BLOCKS, i)
  local front = rotate_blocks(FRONT_BLOCKS, -i)
  local side = SIDE_BLOCKS[i + 1]
  local label = status and ("  " .. M.frame(index) .. " " .. M.text(status)) or ""
  return {
    "   +----+",
    "  /" .. top .. "/|",
    " +----+" .. side .. "|" .. label,
    " |" .. front .. "| +",
    " +----+",
  }
end

function M.line(status, index)
  return M.frame(index) .. " " .. M.text(status)
end

return M
