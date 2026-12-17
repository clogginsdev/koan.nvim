local h = require("helpers")
local loader = require("koan.loader")

local T = {}

function T.spinner_frames_are_braille_and_cycle()
  h.eq(#loader.FRAMES, 10)
  h.eq(loader.frame(1), "⠋")
  h.eq(loader.frame(2), "⠙")
  h.eq(loader.frame(11), "⠋")
  h.eq(loader.frame(0), "⠏")
end

function T.cube_is_square_braille_grid_with_text()
  local rows = loader.parts("thinking", 1)
  h.eq(#rows, 4, "cube should be four braille rows")
  for i, row in ipairs(rows) do
    local width = 0
    for _, part in ipairs(row) do
      width = width + vim.fn.strdisplaywidth(part[1])
    end
    if i == 2 then
      h.ok(width > 8, "middle row should include the status text")
    else
      h.eq(width, 8, "cube should be eight cells wide for a 1:1 visual ratio")
    end
  end
  local joined = loader.line("thinking", 1)
  h.ok(joined:find("thinking...", 1, true) ~= nil)
  h.ok(joined:find("⣿", 1, true) ~= nil, "frame 1 should contain filled braille dots")

  local seen = {}
  for _, row in ipairs(rows) do
    for _, part in ipairs(row) do
      if part[2] then
        seen[part[2]] = true
      end
    end
  end
  h.ok(seen.KoanLoaderBright, "cube should use bright green shading")
  h.ok(seen.KoanLoaderMid or seen.KoanLoaderDim, "cube should use shaded faces")
end

function T.cube_frames_rotate_and_loop()
  local first = loader.line("thinking", 1)
  local second = loader.line("thinking", 2)
  h.ok(first ~= second, "cube should change between frames")
  h.eq(loader.line("thinking", loader.CUBE_FRAMES + 1), first, "cube frames should loop")
  h.eq(loader.line("streaming", 1):find("streaming...", 1, true) ~= nil, true)
end

return T
