local h = require("helpers")
local loader = require("koan.loader")

local T = {}

function T.frames_are_braille_and_cycle()
  h.eq(#loader.FRAMES, 10)
  h.eq(loader.frame(1), "⠋")
  h.eq(loader.frame(2), "⠙")
  h.eq(loader.frame(11), "⠋")
  h.eq(loader.frame(0), "⠏")
end

function T.parts_include_green_spinner_and_status_text()
  local parts = loader.parts("thinking", 1)
  h.eq(parts[1][1], "⠋")
  h.eq(parts[1][2], "KoanLoaderBright")
  h.eq(parts[2][1], " thinking...")
  h.eq(parts[2][2], "KoanMuted")
  h.eq(loader.line("streaming", 2), "⠙ streaming...")
end

return T
