local h = require("helpers")
local config = require("koan.config")

local T = {}

function T.defaults()
  local opts = config.setup()
  h.eq(opts.sidebar, { position = "right", width = 0.33 })
  h.eq(opts.border, "none")
  h.eq(opts.float_title, "padded")
  h.eq(opts.provider, {
    base_url = "https://api.subq.ai/v1",
    model = "subq-savant-1.4",
    api_key_env = "SUBQ_API_KEY",
    max_tokens = 4096,
  })
  h.eq(opts.model_name, "SubQ Savant")
  h.eq(opts.guard_model, "subq-snap-1.2")
  h.eq(opts.max_context_tokens, nil)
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
    transcript_insert = true,
  })
  h.eq(opts.search.provider, "exa")
  h.eq(opts.search.api_key_env, "EXA_API_KEY")
  h.eq(opts.search.trusted.lua, {
    "www.lua.org/manual/5.4",
    "www.lua.org/manual/5.5",
    "lua.org/manual/5.4",
    "lua.org/manual/5.5",
  })
  h.eq(opts.search.trusted.vim, { "neovim.io/doc", "www.lua.org/manual" })
  h.eq(opts.search.trusted.python, { "docs.python.org" })
  h.eq(opts.user_name, nil)
end

function T.search_trusted_extends_without_dropping_defaults()
  local opts = config.setup({
    search = {
      trusted = {
        zig = { "ziglang.org/documentation" },
      },
    },
  })
  h.eq(opts.search.provider, "exa")
  h.eq(opts.search.api_key_env, "EXA_API_KEY")
  h.eq(opts.search.trusted.zig, { "ziglang.org/documentation" })
  h.eq(opts.search.trusted.lua, {
    "www.lua.org/manual/5.4",
    "www.lua.org/manual/5.5",
    "lua.org/manual/5.4",
    "lua.org/manual/5.5",
  })
  h.eq(opts.search.trusted.python, { "docs.python.org" })
  h.eq(config.defaults.search.trusted.zig, nil, "defaults must not be mutated")
  config.setup()
end

function T.top_level_provider_fields_fold_into_provider()
  local opts = config.setup({
    model = "gpt-4o-mini",
    base_url = "https://api.openai.com/v1",
    api_key_env = "OPENAI_API_KEY",
  })
  h.eq(opts.provider, {
    base_url = "https://api.openai.com/v1",
    model = "gpt-4o-mini",
    api_key_env = "OPENAI_API_KEY",
    max_tokens = 4096,
  })
  h.eq(opts.model, nil)
  h.eq(opts.base_url, nil)
  h.eq(opts.api_key_env, nil)
  h.eq(config.defaults.provider.model, "subq-savant-1.4", "defaults must not be mutated")

  local mixed = config.setup({
    model = "old-model",
    base_url = "https://old.example/v1",
    provider = { model = "new-model" },
  })
  h.eq(mixed.provider.model, "new-model")
  h.eq(mixed.provider.base_url, "https://old.example/v1")
  config.setup()
end

function T.is_subq_max_context_and_estimate_tokens()
  config.setup()
  h.eq(config.is_subq(), true)
  h.eq(config.max_context_tokens(), 4000000)

  config.setup({ provider = { model = "subq-savant-2.0" } })
  h.eq(config.is_subq(), true)
  h.eq(config.max_context_tokens(), 4000000)

  config.setup({
    provider = {
      base_url = "https://api.openai.com/v1",
      model = "gpt-4o-mini",
      api_key_env = "OPENAI_API_KEY",
    },
  })
  h.eq(config.is_subq(), false)
  h.eq(config.max_context_tokens(), 128000)

  config.setup({
    provider = {
      base_url = "http://127.0.0.1:11434/v1",
      model = "qwen2.5-coder:7b",
      api_key_env = "",
    },
    max_context_tokens = 32000,
  })
  h.eq(config.is_subq(), false)
  h.eq(config.max_context_tokens(), 32000)

  h.eq(config.estimate_tokens(""), 0)
  h.eq(config.estimate_tokens("a"), 1)
  h.eq(config.estimate_tokens("abcd"), 1)
  h.eq(config.estimate_tokens("abcde"), 2)
  h.eq(config.estimate_tokens(string.rep("x", 100)), 25)
  config.setup()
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
