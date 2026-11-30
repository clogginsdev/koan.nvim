local config = require("piwright.config")
local subq = require("piwright.subq")

local M = {}

function M.check()
  vim.health.start("piwright")

  local has_curl = vim.fn.executable("curl") == 1
  if has_curl then
    vim.health.ok("curl is installed")
  else
    vim.health.error("curl is not installed")
  end

  local env_name = config.options.api_key_env or "SUBQ_API_KEY"
  if subq.api_key() then
    vim.health.ok(env_name .. " is set")
  else
    vim.health.error(env_name .. " is not set")
  end

  if vim.fn.has("nvim-0.10") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.warn("Neovim 0.10+ is recommended")
  end

  if not has_curl then
    return
  end

  local done = false
  local ok_model = false
  local message = nil

  subq.check_models(function(ok, msg)
    ok_model = ok
    message = msg
    done = true
  end)

  local timeout_ms = (config.options.timeout_seconds or 30) * 1000
  local finished = vim.wait(timeout_ms, function()
    return done
  end, 20)

  if not finished then
    vim.health.error("timed out checking " .. (config.options.model or "model"))
  elseif ok_model then
    vim.health.ok(message)
  else
    vim.health.error(message or "model check failed")
  end
end

return M
