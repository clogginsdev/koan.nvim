local M = {}

-- Plain ASCII spinner frames so the winbar renders the same everywhere.
M.FRAMES = { "|", "/", "-", "\\" }

local CUBE_FRAMES = 4
local BLOCK_GROUPS = { "KoanLoaderBright", "KoanLoaderMid", "KoanLoaderDim" }
local EDGE_GROUP = "KoanLoaderEdge"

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

local function span(text, group)
  return { text, group }
end

-- A run of green blocks whose shade shifts along the face each frame.
local function shaded_blocks(count, shift, reverse)
  local parts = {}
  for k = 0, count - 1 do
    local offset = reverse and (k - shift) or (k + shift)
    local group = BLOCK_GROUPS[(offset % #BLOCK_GROUPS) + 1]
    parts[#parts + 1] = span("█", group)
  end
  return parts
end

local function append(dst, src)
  for _, part in ipairs(src) do
    dst[#dst + 1] = part
  end
  return dst
end

-- Colored block cube with shifting green blocks and small status text.
function M.cube_parts(index, status)
  local i = ((tonumber(index) or 1) - 1) % CUBE_FRAMES
  local top = shaded_blocks(6, i, false)
  local front = shaded_blocks(6, i, true)
  local side = { { "█", BLOCK_GROUPS[(i % #BLOCK_GROUPS) + 1] } }
  local label = status and ({
    span(M.frame(index), "KoanLoaderAccent"),
    span(" ", "KoanLoaderAccent"),
    span(M.text(status), "KoanMuted"),
  }) or {}

  local row3 = append(append({
    span(" +------+", EDGE_GROUP),
  }, side), {
    span("|  ", EDGE_GROUP),
  })
  append(row3, label)

  return {
    { span("   +------+", EDGE_GROUP) },
    append(append({ span("  /", EDGE_GROUP) }, top), { span("/|", EDGE_GROUP) }),
    row3,
    append(append({ span(" |", EDGE_GROUP) }, front), { span("| +", EDGE_GROUP) }),
    { span(" +------+", EDGE_GROUP) },
  }
end

local function parts_text(parts)
  local out = {}
  for _, part in ipairs(parts) do
    out[#out + 1] = part[1]
  end
  return table.concat(out)
end

-- Plain-text rows (used by tests and simple callers).
function M.cube(index, status)
  local lines = {}
  for _, parts in ipairs(M.cube_parts(index, status)) do
    lines[#lines + 1] = parts_text(parts)
  end
  return lines
end

function M.line(status, index)
  return M.frame(index) .. " " .. M.text(status)
end

return M
