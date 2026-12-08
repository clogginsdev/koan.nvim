local M = {}

M.defaults = {
  sidebar = { position = "right", width = 0.33 },
  border = "none",
  float_title = "padded",
  provider = {
    base_url = "https://api.subq.ai/v1",
    model = "subq-savant-1.4",
    api_key_env = "SUBQ_API_KEY",
    max_tokens = 4096,
  },
  model_name = "SubQ Savant",
  guard_model = "subq-snap-1.2",
  max_context_tokens = nil,
  reasoning_effort = nil,
  timeout_seconds = 30,
  retry_seconds = 20,
  guard = { enabled = true, threshold = 0.5, max_regenerations = 2 },
  review = { every_nth_save = 2, max_visible = 3 },
  search = {
    provider = "exa",
    api_key_env = "EXA_API_KEY",
    trusted = {
      lua = {
        "www.lua.org/manual/5.4",
        "www.lua.org/manual/5.5",
        "lua.org/manual/5.4",
        "lua.org/manual/5.5",
      },
      vim = { "neovim.io/doc", "www.lua.org/manual" },
      javascript = { "developer.mozilla.org" },
      javascriptreact = { "developer.mozilla.org", "react.dev/reference" },
      typescript = { "developer.mozilla.org", "www.typescriptlang.org/docs" },
      typescriptreact = { "developer.mozilla.org", "www.typescriptlang.org/docs", "react.dev/reference" },
      python = { "docs.python.org" },
      html = { "developer.mozilla.org" },
      css = { "developer.mozilla.org" },
      rust = { "doc.rust-lang.org" },
      go = { "pkg.go.dev", "go.dev/doc" },
      c = { "en.cppreference.com/w/c" },
      cpp = { "en.cppreference.com/w/cpp" },
      ruby = { "docs.ruby-lang.org" },
      sh = { "www.gnu.org/software/bash/manual" },
      bash = { "www.gnu.org/software/bash/manual" },
    },
  },
  keymaps = {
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
  },
  check_on_startup = true,
  user_name = nil,
}

M.options = vim.deepcopy(M.defaults)

function M.is_subq()
  local url = M.options.provider and M.options.provider.base_url or ""
  return type(url) == "string" and url:find("api.subq.ai", 1, true) ~= nil
end

function M.max_context_tokens()
  if type(M.options.max_context_tokens) == "number" then
    return M.options.max_context_tokens
  end
  local model = M.options.provider and M.options.provider.model or ""
  if type(model) == "string" and vim.startswith(model, "subq-savant") then
    return 4000000
  end
  return 128000
end

function M.estimate_tokens(text)
  if type(text) ~= "string" then
    return 0
  end
  return math.floor((#text + 3) / 4)
end

function M.setup(opts)
  local user = opts and vim.deepcopy(opts) or {}
  if user.model ~= nil or user.base_url ~= nil or user.api_key_env ~= nil then
    user.provider = type(user.provider) == "table" and user.provider or {}
    if user.base_url ~= nil and user.provider.base_url == nil then
      user.provider.base_url = user.base_url
    end
    if user.model ~= nil and user.provider.model == nil then
      user.provider.model = user.model
    end
    if user.api_key_env ~= nil and user.provider.api_key_env == nil then
      user.provider.api_key_env = user.api_key_env
    end
    user.base_url = nil
    user.model = nil
    user.api_key_env = nil
  end
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user)
  if opts and opts.keymaps == true then
    merged.keymaps = vim.deepcopy(M.defaults.keymaps)
  elseif opts and opts.keymaps == false then
    merged.keymaps = false
  end
  M.options = merged
  if M.options.reasoning_effort == "none" then
    M.options.reasoning_effort = nil
    vim.notify(
      'koan: reasoning_effort "none" is not allowed; using the model default',
      vim.log.levels.WARN
    )
  end
  return M.options
end

return M
