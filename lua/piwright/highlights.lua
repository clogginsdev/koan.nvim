local M = {}

local GROUPS = {
  PiwrightNormal = { fg = "#C9CCD1", bg = "#151619" },
  PiwrightSeparator = { fg = "#151619", bg = "#151619" },
  PiwrightFloat = { fg = "#C9CCD1", bg = "#1B1D20" },
  PiwrightFloatTitle = { fg = "#E6E7E9", bg = "#222428" },
  PiwrightUser = { fg = "#E6E7E9", bg = "#1B1D20" },
  PiwrightTutor = { fg = "#7AA7FF" },
  PiwrightText = { fg = "#C9CCD1" },
  PiwrightHint = { fg = "#B7A4F5" },
  PiwrightDocs = { fg = "#B9D9D5", bg = "#182120" },
  PiwrightDocsTag = { fg = "#7FC8C2", bg = "#182120" },
  PiwrightWarn = { fg = "#E5A54B", bg = "#24201C" },
  PiwrightWarnText = { fg = "#E5A54B" },
  PiwrightGhost = { fg = "#7C818A", italic = true },
  PiwrightGhostSign = { fg = "#A88450" },
  PiwrightGhostStale = { fg = "#5C6068", italic = true },
  PiwrightSolved = { fg = "#4CC38A" },
  PiwrightError = { fg = "#EF6B6B", bg = "#241C1F" },
  PiwrightErrorCard = { bg = "#241C1F" },
  PiwrightMuted = { fg = "#9398A1" },
}

function M.setup()
  for name, spec in pairs(GROUPS) do
    local hl = vim.tbl_extend("force", spec, { default = true })
    vim.api.nvim_set_hl(0, name, hl)
  end
end

return M
