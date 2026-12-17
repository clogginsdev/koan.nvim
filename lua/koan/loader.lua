local M = {}

-- Single braille spinner frames for the one-line sidebar/status spinners.
M.FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

-- 8 frames over a quarter turn; a cube at 90° matches 0°, so it loops cleanly.
M.CUBE_FRAMES = 8

local GRID_W, GRID_H = 16, 16
local CELLS_W, CELLS_H = 8, 4
local SCALE = 3.9
local TILT = 0.45
local LIGHT = { -0.35, 0.75, 0.55 }

local VERTICES = {
  { -1, -1, -1 },
  { 1, -1, -1 },
  { 1, 1, -1 },
  { -1, 1, -1 },
  { -1, -1, 1 },
  { 1, -1, 1 },
  { 1, 1, 1 },
  { -1, 1, 1 },
}
local FACES = {
  { 1, 2, 3, 4 },
  { 5, 6, 7, 8 },
  { 1, 2, 6, 5 },
  { 4, 3, 7, 8 },
  { 1, 4, 8, 5 },
  { 2, 3, 7, 6 },
}

local BRAILLE_BITS = {
  { 0x01, 0x08 },
  { 0x02, 0x10 },
  { 0x04, 0x20 },
  { 0x40, 0x80 },
}

local cube_cache = {}

local function vlen(x, y, z)
  return math.sqrt(x * x + y * y + z * z)
end

local function rotate(v, angle)
  local x, y, z = v[1], v[2], v[3]
  local ca, sa = math.cos(angle), math.sin(angle)
  local x1 = x * ca + z * sa
  local z1 = -x * sa + z * ca
  local ct, st = math.cos(TILT), math.sin(TILT)
  local y2 = y * ct - z1 * st
  local z2 = y * st + z1 * ct
  return { x1, y2, z2 }
end

local function point_in_poly(px, py, poly)
  local pos, neg = false, false
  for i = 1, #poly do
    local a = poly[i]
    local b = poly[(i % #poly) + 1]
    local cross = (b[1] - a[1]) * (py - a[2]) - (b[2] - a[2]) * (px - a[1])
    if cross > 1e-9 then
      pos = true
    elseif cross < -1e-9 then
      neg = true
    end
  end
  return not (pos and neg)
end

local function shade_group(shade)
  if shade > 0.65 then
    return "KoanLoaderBright"
  end
  if shade > 0.25 then
    return "KoanLoaderMid"
  end
  return "KoanLoaderDim"
end

local function build_cube_frame(index)
  local cached = cube_cache[index]
  if cached then
    return cached
  end

  local angle = ((index - 1) % M.CUBE_FRAMES) * (math.pi / 2) / M.CUBE_FRAMES
  local rot_verts = {}
  local projected = {}
  for i, v in ipairs(VERTICES) do
    local r = rotate(v, angle)
    rot_verts[i] = r
    projected[i] = { 7.5 + r[1] * SCALE, 7.5 - r[2] * SCALE }
  end
  local ln = vlen(LIGHT[1], LIGHT[2], LIGHT[3])
  local lx, ly, lz = LIGHT[1] / ln, LIGHT[2] / ln, LIGHT[3] / ln

  local visible = {}
  for _, face in ipairs(FACES) do
    local nx, ny, nz = 0, 0, 0
    for _, i in ipairs(face) do
      local v = VERTICES[i]
      nx, ny, nz = nx + v[1], ny + v[2], nz + v[3]
    end
    local nlen = vlen(nx, ny, nz)
    nx, ny, nz = nx / nlen, ny / nlen, nz / nlen
    local rn = rotate({ nx, ny, nz }, angle)
    if rn[3] > 0 then
      local depth = 0
      local poly = {}
      for k, i in ipairs(face) do
        depth = depth + rot_verts[i][3]
        poly[k] = projected[i]
      end
      local shade = rn[1] * lx + rn[2] * ly + rn[3] * lz
      visible[#visible + 1] = { depth = depth / #face, shade = shade, poly = poly }
    end
  end
  table.sort(visible, function(a, b)
    return a.depth < b.depth
  end)

  local grid = {}
  for y = 1, GRID_H do
    grid[y] = {}
  end
  for _, info in ipairs(visible) do
    local group = shade_group(info.shade)
    for y = 0, GRID_H - 1 do
      for x = 0, GRID_W - 1 do
        if point_in_poly(x + 0.5, y + 0.5, info.poly) then
          grid[y + 1][x + 1] = group
        end
      end
    end
  end

  local rows = {}
  for cy = 0, CELLS_H - 1 do
    local parts = {}
    local last_group, last_text = nil, nil
    local function flush()
      if last_text then
        parts[#parts + 1] = { last_text, last_group }
      end
      last_text, last_group = nil, nil
    end
    for cx = 0, CELLS_W - 1 do
      local mask, group = 0, nil
      for dy = 0, 3 do
        for dx = 0, 1 do
          local gx = cx * 2 + dx + 1
          local gy = cy * 4 + dy + 1
          local g = grid[gy][gx]
          if g then
            mask = mask + BRAILLE_BITS[dy + 1][dx + 1]
            if not group then
              group = g
            end
          end
        end
      end
      local ch = mask == 0 and " " or vim.fn.nr2char(0x2800 + mask)
      if last_text ~= nil and last_group == group then
        last_text = last_text .. ch
      else
        flush()
        last_text, last_group = ch, group
      end
    end
    flush()
    rows[cy + 1] = parts
  end

  cube_cache[index] = rows
  return rows
end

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

-- Braille-dot cube (8 cells by 4 rows, square in the terminal) with small text.
function M.parts(status, index)
  local frame_index = ((tonumber(index) or 1) - 1) % M.CUBE_FRAMES + 1
  local source = build_cube_frame(frame_index)
  local rows = {}
  for i, parts in ipairs(source) do
    local copy = {}
    for _, part in ipairs(parts) do
      copy[#copy + 1] = part
    end
    if i == 2 and status then
      copy[#copy + 1] = { "  " .. M.text(status), "KoanMuted" }
    end
    rows[i] = copy
  end
  return rows
end

local function parts_text(parts)
  local out = {}
  for _, part in ipairs(parts) do
    out[#out + 1] = part[1]
  end
  return table.concat(out)
end

function M.line(status, index)
  local lines = {}
  for _, parts in ipairs(M.parts(status, index)) do
    lines[#lines + 1] = parts_text(parts)
  end
  return table.concat(lines, "\n")
end

return M
