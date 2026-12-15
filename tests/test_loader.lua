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

return T
