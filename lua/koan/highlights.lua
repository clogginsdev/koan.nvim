local M = {}

local GROUPS = {
  KoanNormal = { fg = "#C9CCD1", bg = "#151619" },
  KoanSeparator = { fg = "#151619", bg = "#151619" },
  KoanFloat = { fg = "#C9CCD1", bg = "#1B1D20" },
  KoanFloatTitle = { fg = "#E6E7E9", bg = "#222428" },
  KoanUser = { fg = "#E6E7E9", bg = "#1B1D20" },
  KoanTutor = { fg = "#7AA7FF" },
  KoanLoaderBright = { fg = "#79DD82" },
  KoanLoaderMid = { fg = "#4FAE5E" },
  KoanLoaderDim = { fg = "#2C4A2E" },
  KoanLoaderEdge = { fg = "#D9DFE5" },
  KoanLoaderAccent = { fg = "#CFA5FB" },
  KoanText = { fg = "#C9CCD1" },
  KoanHint = { fg = "#B7A4F5" },
  KoanDocs = { fg = "#B9D9D5", bg = "#182120" },
  KoanDocsTag = { fg = "#7FC8C2", bg = "#182120" },
  KoanWarn = { fg = "#E5A54B", bg = "#24201C" },
  KoanWarnText = { fg = "#E5A54B" },
  KoanGhost = { fg = "#7C818A", italic = true },
  KoanGhostSign = { fg = "#A88450" },
  KoanGhostStale = { fg = "#5C6068", italic = true },
  KoanSolved = { fg = "#4CC38A" },
  KoanError = { fg = "#EF6B6B", bg = "#241C1F" },
  KoanErrorCard = { bg = "#241C1F" },
  KoanMuted = { fg = "#9398A1" },
}

function M.setup()
  for name, spec in pairs(GROUPS) do
    local hl = vim.tbl_extend("force", spec, { default = true })
    vim.api.nvim_set_hl(0, name, hl)
  end
end

return M
