local h = require("helpers")
local config = require("koan.config")

local T = {}

function T.defaults()
  local opts = config.setup()
  h.eq(opts.sidebar, { position = "right", width = 0.33 })
  h.eq(opts.border, "none")
  h.eq(opts.float_title, "padded")
  h.eq(opts.model, "subq-savant-1.4")
  h.eq(opts.model_name, "SubQ Savant")
  h.eq(opts.guard_model, "subq-snap-1.2")
  h.eq(opts.base_url, "https://api.subq.ai/v1")
  h.eq(opts.api_key_env, "SUBQ_API_KEY")
  h.eq(opts.reasoning_effort, nil)
  h.eq(opts.timeout_seconds, 30)
  h.eq(opts.retry_seconds, 20)
  h.eq(opts.guard, { enabled = true, threshold = 0.5, max_regenerations = 2 })
  h.eq(opts.review, { every_nth_save = 2, max_visible = 3 })
  h.eq(opts.keymaps, {
    prefix = "<leader>p",
    toggle = "p",
    pick = "h",
    next = "n",
    back = "b",
    review = "r",
    example = "e",
    solved = "s",
    dismiss = "d",
    why = "w",
    ask = "a",
    ask_sidebar = "A",
  })
  h.eq(opts.user_name, nil)
end

function T.keymaps_merge_and_boolean_compat()
  local custom = config.setup({ keymaps = { prefix = "<leader>k", review = false } })
  h.eq(custom.keymaps.prefix, "<leader>k")
  h.eq(custom.keymaps.toggle, "p")
  h.eq(custom.keymaps.review, false)
  h.eq(config.defaults.keymaps.prefix, "<leader>p", "defaults must not be mutated")
  h.eq(config.defaults.keymaps.review, "r", "defaults must not be mutated")

  local enabled = config.setup({ keymaps = true })
  h.eq(enabled.keymaps, config.defaults.keymaps)

  local disabled = config.setup({ keymaps = false })
  h.eq(disabled.keymaps, false)

  config.setup()
end

function T.merge_preserves_unspecified_nested_defaults()
  local opts = config.setup({
    border = "rounded",
    user_name = "Chris",
    guard = { threshold = 0.7 },
    sidebar = { width = 0.4 },
    reasoning_effort = "high",
  })
  h.eq(opts.border, "rounded")
  h.eq(opts.user_name, "Chris")
  h.eq(opts.guard, { enabled = true, threshold = 0.7, max_regenerations = 2 })
  h.eq(opts.sidebar, { position = "right", width = 0.4 })
  h.eq(opts.reasoning_effort, "high")
  h.eq(config.defaults.border, "none", "defaults must not be mutated")
  config.setup()
end

function T.reasoning_effort_none_is_dropped_with_warning()
  local noticed = {}
  local orig_notify = vim.notify
  vim.notify = function(msg, level)
    noticed[#noticed + 1] = { msg = msg, level = level }
  end

  local ok, err = pcall(function()
    local opts = config.setup({ reasoning_effort = "none" })
    h.eq(opts.reasoning_effort, nil)
    h.eq(#noticed, 1)
    h.eq(
      noticed[1].msg,
      'koan: reasoning_effort "none" is not allowed; using the model default'
    )
    h.eq(noticed[1].level, vim.log.levels.WARN)
  end)

  vim.notify = orig_notify
  config.setup()
  if not ok then
    error(err)
  end
end

return T
