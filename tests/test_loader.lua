local h = require("helpers")
local loader = require("koan.loader")

local T = {}

function T.frames_are_ascii_and_cycle()
  h.eq(loader.FRAMES, { "|", "/", "-", "\\" })
  h.eq(loader.frame(1), "|")
  h.eq(loader.frame(2), "/")
  h.eq(loader.frame(3), "-")
  h.eq(loader.frame(4), "\\")
  h.eq(loader.frame(5), "|")
  h.eq(loader.frame(0), "\\")
end

function T.line_includes_status_text()
  h.eq(loader.line("thinking", 1), "| thinking...")
  h.eq(loader.line("streaming", 2), "/ streaming...")
end

function T.cube_frames_use_blocks_and_shift_between_frames()
  local first = table.concat(loader.cube(1, "thinking"), "\n")
  local second = table.concat(loader.cube(2, "thinking"), "\n")
  h.ok(first:find("+------+", 1, true) ~= nil, "cube should render box edges")
  h.ok(first:find("█", 1, true) ~= nil, "cube should render block faces")
  h.ok(first:find("thinking...", 1, true) ~= nil, "cube should include status text")
  h.ok(first ~= second, "cube blocks should shift between frames")

  local seen_groups = {}
  for _, row in ipairs(loader.cube_parts(1, "thinking")) do
    for _, part in ipairs(row) do
      if part[2] then
        seen_groups[part[2]] = true
      end
    end
  end
  h.ok(seen_groups.KoanLoaderBright, "cube should use bright green blocks")
  h.ok(seen_groups.KoanLoaderDim, "cube should use shaded green blocks")
  h.ok(seen_groups.KoanLoaderEdge, "cube should use light edge color")

  for i = 1, 4 do
    local joined = table.concat(loader.cube(i, "streaming"), "\n")
    h.ok(joined:find("streaming...", 1, true) ~= nil)
  end
end

return T
