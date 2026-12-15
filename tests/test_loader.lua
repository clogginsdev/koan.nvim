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

function T.cube_frames_are_ascii_and_shift_blocks()
  local first = table.concat(loader.cube(1, "thinking"), "\n")
  local second = table.concat(loader.cube(2, "thinking"), "\n")
  h.ok(first:find("+----+", 1, true) ~= nil, "cube should render box edges")
  h.ok(first:find("thinking...", 1, true) ~= nil, "cube should include status text")
  h.ok(first ~= second, "cube blocks should shift between frames")
  for i = 1, 4 do
    local joined = table.concat(loader.cube(i, "streaming"), "\n")
    local non_ascii = joined:find("[^%z\1-\127]")
    h.eq(non_ascii, nil, "cube frame " .. i .. " must be pure ASCII")
    h.ok(joined:find("streaming...", 1, true) ~= nil)
  end
end

return T
