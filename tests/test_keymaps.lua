local h = require("helpers")
local ask = require("koan.ask")
local coach_float = require("koan.coach_float")
local config = require("koan.config")
local health = require("koan.health")
local koan = require("koan")
local sidebar = require("koan.sidebar")
local provider = require("koan.provider")

local T = {}

local NORMAL_SUFFIXES = { "p", "h", "n", "b", "r", "e", "s", "d", "w", "a", "A" }
local VISUAL_SUFFIXES = { "a", "A" }

local function has_global_map(lhs, mode)
  local m = vim.fn.maparg(lhs, mode, false, true)
  return type(m) == "table" and next(m) ~= nil and (m.buffer or 0) == 0, m
end

local function find_buf_map(buf, mode, lhs)
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
    if m.lhs == lhs then
      return m
    end
  end
  return nil
end

function T.prefix_override_changes_lhs()
  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false })
    koan.setup({
      check_on_startup = false,
      keymaps = { prefix = "<leader>k" },
    })

    for _, suffix in ipairs(NORMAL_SUFFIXES) do
      local set_k, mk = has_global_map("<leader>k" .. suffix, "n")
      h.ok(set_k, "expected normal map <leader>k" .. suffix)
      h.ok(type(mk.desc) == "string" and mk.desc ~= "", "missing desc on <leader>k" .. suffix)

      local set_p = has_global_map("<leader>p" .. suffix, "n")
      h.eq(set_p, false, "unexpected default map <leader>p" .. suffix)
    end

    for _, suffix in ipairs(VISUAL_SUFFIXES) do
      local set_k, mk = has_global_map("<leader>k" .. suffix, "x")
      h.ok(set_k, "expected visual map <leader>k" .. suffix)
      h.ok(type(mk.desc) == "string" and mk.desc ~= "", "missing desc on <leader>k" .. suffix)

      local set_p = has_global_map("<leader>p" .. suffix, "x")
      h.eq(set_p, false, "unexpected default map <leader>p" .. suffix)
    end
  end)

  koan.setup({ check_on_startup = false, keymaps = false })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.per_map_false_skips_entry()
  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false })
    koan.setup({
      check_on_startup = false,
      keymaps = { review = false, ask = false },
    })

    h.eq(has_global_map("<leader>pr", "n"), false, "review = false must skip <leader>pr")
    h.eq(has_global_map("<leader>pa", "n"), false, "ask = false must skip normal <leader>pa")
    h.eq(has_global_map("<leader>pa", "x"), false, "ask = false must skip <leader>pa")

    local has_toggle, mt = has_global_map("<leader>pp", "n")
    h.ok(has_toggle, "<leader>pp should still be mapped")
    h.ok(type(mt.desc) == "string" and mt.desc ~= "")

    local has_sidebar, ms = has_global_map("<leader>pA", "x")
    h.ok(has_sidebar, "<leader>pA should still be mapped")
    h.ok(type(ms.desc) == "string" and ms.desc ~= "")
    local has_normal_sidebar, mn = has_global_map("<leader>pA", "n")
    h.ok(has_normal_sidebar, "normal <leader>pA should still be mapped")
    h.ok(type(mn.desc) == "string" and mn.desc ~= "")

    koan.setup({ check_on_startup = false, keymaps = { ask_sidebar = false } })
    h.eq(has_global_map("<leader>pA", "n"), false)
    h.eq(has_global_map("<leader>pA", "x"), false)
  end)

  koan.setup({ check_on_startup = false, keymaps = false })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.keymaps_false_and_true()
  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false, keymaps = true })
    for _, suffix in ipairs(NORMAL_SUFFIXES) do
      h.ok(has_global_map("<leader>p" .. suffix, "n"), "keymaps = true should map <leader>p" .. suffix)
    end
    for _, suffix in ipairs(VISUAL_SUFFIXES) do
      h.ok(has_global_map("<leader>p" .. suffix, "x"), "keymaps = true should map <leader>p" .. suffix)
    end

    koan.setup({ check_on_startup = false, keymaps = false })
    for _, suffix in ipairs(NORMAL_SUFFIXES) do
      h.eq(has_global_map("<leader>p" .. suffix, "n"), false, "keymaps = false must skip <leader>p" .. suffix)
    end
    for _, suffix in ipairs(VISUAL_SUFFIXES) do
      h.eq(has_global_map("<leader>p" .. suffix, "x"), false, "keymaps = false must skip <leader>p" .. suffix)
    end
  end)

  koan.setup({ check_on_startup = false, keymaps = false })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.no_global_maps_for_bare_keys()
  local before_next_qf = vim.fn.maparg("]q", "n", false, true)
  local before_prev_qf = vim.fn.maparg("[q", "n", false, true)

  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false })

    for _, key in ipairs({ "q", "r", "s", "n", "d", "1", "2", "3" }) do
      h.eq(has_global_map(key, "n"), false, "bare global normal map must not exist for " .. key)
    end

    local after_next_qf = vim.fn.maparg("]q", "n", false, true)
    local after_prev_qf = vim.fn.maparg("[q", "n", false, true)
    h.eq(after_next_qf.desc, before_next_qf.desc, "]q must not be altered by Koan")
    h.eq(after_next_qf.rhs, before_next_qf.rhs, "]q must not be altered by Koan")
    h.eq(after_prev_qf.desc, before_prev_qf.desc, "[q must not be altered by Koan")
    h.eq(after_prev_qf.rhs, before_prev_qf.rhs, "[q must not be altered by Koan")
    h.eq((after_next_qf.desc or ""):find("Koan", 1, true), nil)
    h.eq((after_prev_qf.desc or ""):find("Koan", 1, true), nil)
  end)

  koan.setup({ check_on_startup = false, keymaps = false })
  config.setup()
  if not ok then
    error(err)
  end
end

function T.buffer_local_maps_have_descs_and_ask_ctrl_o_is_normal_only()
  local code_win = sidebar.code_win()
  vim.api.nvim_set_current_win(code_win)
  local code_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(code_buf)
  vim.api.nvim_buf_set_lines(code_buf, 0, -1, false, { "local x = 1", "return x" })
  vim.api.nvim_buf_set_mark(code_buf, "<", 1, 0, {})
  vim.api.nvim_buf_set_mark(code_buf, ">", 2, 0, {})

  local ok, err = pcall(function()
    ask.open(false)
    vim.cmd("stopinsert")
    local fwin = vim.api.nvim_get_current_win()
    local fbuf = vim.api.nvim_win_get_buf(fwin)

    local co_n = find_buf_map(fbuf, "n", "<C-O>")
    h.ok(co_n ~= nil, "ask float must map <C-o> in normal mode")
    h.ok(type(co_n.desc) == "string" and co_n.desc ~= "", "ask float <C-o> needs desc")
    h.eq(find_buf_map(fbuf, "i", "<C-O>"), nil, "ask float must not map <C-o> in insert mode")

    for _, mode in ipairs({ "n", "i" }) do
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(fbuf, mode)) do
        h.ok(type(m.desc) == "string" and m.desc ~= "", "ask float map missing desc: " .. mode .. " " .. m.lhs)
      end
    end
    for _, key in ipairs({ "q", "n", "r" }) do
      h.ok(find_buf_map(fbuf, "n", key) ~= nil, "ask float missing normal " .. key)
      h.eq(find_buf_map(fbuf, "i", key), nil, "ask float must not map insert " .. key)
    end
    vim.api.nvim_win_close(fwin, true)

    vim.api.nvim_set_current_win(code_win)
    sidebar.open()
    local checked_sidebar_bufs = 0
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local b = vim.api.nvim_win_get_buf(win)
      if vim.bo[b].filetype == "koan" then
        checked_sidebar_bufs = checked_sidebar_bufs + 1
        for _, mode in ipairs({ "n", "i" }) do
          for _, m in ipairs(vim.api.nvim_buf_get_keymap(b, mode)) do
            h.ok(type(m.desc) == "string" and m.desc ~= "", "sidebar map missing desc: " .. mode .. " " .. m.lhs)
          end
        end
      end
    end
    h.eq(checked_sidebar_bufs, 2, "expected transcript and input sidebar buffers")
    sidebar.close()

    vim.api.nvim_set_current_win(code_win)
    local cwin = coach_float.open({
      bufnr = code_buf,
      line = 1,
      short = "Check this.",
      explanation = "Why is x 1?",
    })
    local cbuf = vim.api.nvim_win_get_buf(cwin)
    for _, key in ipairs({ "n", "s", "d", "q", "<Esc>" }) do
      local m = find_buf_map(cbuf, "n", key)
      h.ok(m ~= nil, "coach float missing normal " .. key)
      h.ok(type(m.desc) == "string" and m.desc ~= "", "coach float map missing desc: " .. key)
    end
    coach_float.close()
  end)

  vim.cmd("stopinsert")
  coach_float.close()
  sidebar.close()
  if vim.api.nvim_win_is_valid(code_win) then
    vim.api.nvim_set_current_win(code_win)
  end
  if vim.api.nvim_buf_is_valid(code_buf) then
    vim.api.nvim_buf_delete(code_buf, { force = true })
  end
  if not ok then
    error(err)
  end
end

function T.conflict_detection_and_health_warn()
  local orig_health = vim.health
  local orig_check_models = provider.check_models
  local warns = {}

  vim.health = {
    start = function() end,
    ok = function() end,
    warn = function(msg)
      warns[#warns + 1] = msg
    end,
    error = function() end,
  }
  provider.check_models = function(cb)
    cb(true, "ok")
  end

  local ok, err = pcall(function()
    koan.setup({ check_on_startup = false, keymaps = false })
    vim.keymap.set("n", "<leader>pp", ":echo 'user'<CR>", { desc = "User custom map" })
    vim.keymap.set("n", "<leader>pa", ":echo 'user normal'<CR>")
    vim.keymap.set("x", "<leader>pa", ":echo 'user visual'<CR>")

    koan.setup({ check_on_startup = false })

    h.eq(#koan.keymap_conflicts, 3)
    h.eq(koan.keymap_conflicts[1].lhs, "<leader>pp")
    h.eq(koan.keymap_conflicts[1].mode, "n")
    h.eq(koan.keymap_conflicts[1].desc, "User custom map")
    h.eq(koan.keymap_conflicts[2].lhs, "<leader>pa")
    h.eq(koan.keymap_conflicts[2].mode, "n")
    h.eq(koan.keymap_conflicts[2].rhs, ":echo 'user normal'<CR>")
    h.eq(koan.keymap_conflicts[3].lhs, "<leader>pa")
    h.eq(koan.keymap_conflicts[3].mode, "x")
    h.eq(koan.keymap_conflicts[3].rhs, ":echo 'user visual'<CR>")

    health.check()

    local joined = table.concat(warns, "\n")
    h.ok(joined:find("<leader>pp", 1, true) ~= nil, "health should warn about <leader>pp conflict")
    h.ok(joined:find("User custom map", 1, true) ~= nil, "health should mention previous desc")
    h.ok(joined:find("<leader>pa", 1, true) ~= nil, "health should warn about <leader>pa conflict")
    h.ok(joined:find(":echo 'user visual'<CR>", 1, true) ~= nil, "health should mention previous rhs")

    koan.setup({ check_on_startup = false })
    h.eq(#koan.keymap_conflicts, 0, "re-running setup should not conflict with Koan's own maps")
  end)

  vim.health = orig_health
  provider.check_models = orig_check_models
  koan.setup({ check_on_startup = false, keymaps = false })
  pcall(vim.keymap.del, "n", "<leader>pp")
  pcall(vim.keymap.del, "n", "<leader>pa")
  pcall(vim.keymap.del, "x", "<leader>pa")
  config.setup()
  if not ok then
    error(err)
  end
end

return T
