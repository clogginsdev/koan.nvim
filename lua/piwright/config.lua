local M = {}

M.defaults = {
  sidebar = { position = "right", width = 0.33 },
  border = "none",
  float_title = "padded",
  model = "subq-savant-1.4",
  model_name = "SubQ Savant",
  guard_model = "subq-snap-1.2",
  base_url = "https://api.subq.ai/v1",
  api_key_env = "SUBQ_API_KEY",
  reasoning_effort = nil,
  timeout_seconds = 30,
  retry_seconds = 20,
  guard = { enabled = true, threshold = 0.5, max_regenerations = 2 },
  review = { every_nth_save = 2, max_visible = 3 },
  keymaps = true,
  check_on_startup = true,
  user_name = nil,
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  if M.options.reasoning_effort == "none" then
    M.options.reasoning_effort = nil
    vim.notify(
      'piwright: reasoning_effort "none" is not allowed; using the model default',
      vim.log.levels.WARN
    )
  end
  return M.options
end

return M
