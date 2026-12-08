local config = require("koan.config")
local koan = require("koan")
local provider = require("koan.provider")
local search = require("koan.search")

local M = {}

function M.check()
  vim.health.start("koan")

  local has_curl = vim.fn.executable("curl") == 1
  if has_curl then
    vim.health.ok("curl is installed")
  else
    vim.health.error("curl is not installed")
  end

  local env_name = config.options.provider and config.options.provider.api_key_env
  if provider.api_key() then
    vim.health.ok(env_name .. " is set")
  elseif type(env_name) == "string" and env_name ~= "" then
    vim.health.warn(env_name .. " is not set (optional for local providers)")
  else
    vim.health.warn("no API key configured (optional for local providers)")
  end

  local search_cfg = config.options.search or {}
  local search_env = search_cfg.api_key_env
  if search.enabled() then
    vim.health.ok("docs search is on (Exa)")
  else
    local report = vim.health.info or vim.health.ok
    if search_cfg.provider == "exa" and type(search_env) == "string" and search_env ~= "" then
      report("docs search is off (no " .. search_env .. ")")
    else
      report("docs search is off")
    end
  end

  if vim.fn.has("nvim-0.10") == 1 then
    vim.health.ok("Neovim " .. tostring(vim.version()))
  else
    vim.health.warn("Neovim 0.10+ is recommended")
  end

  for _, conflict in ipairs(koan.keymap_conflicts or {}) do
    local prev = (conflict.desc and conflict.desc ~= "") and conflict.desc
      or (conflict.rhs and conflict.rhs ~= "") and conflict.rhs
      or "<Lua callback>"
    vim.health.warn(
      string.format("keymap %s (%s) overwrote existing mapping: %s", conflict.lhs, conflict.mode, prev)
    )
  end

  if not has_curl then
    return
  end

  local done = false
  local ok_model = false
  local message = nil
  local level = nil

  provider.check_models(function(ok, msg, lvl)
    ok_model = ok
    message = msg
    level = lvl
    done = true
  end)

  local timeout_ms = (config.options.timeout_seconds or 30) * 1000
  local finished = vim.wait(timeout_ms, function()
    return done
  end, 20)

  if not finished then
    vim.health.error("timed out checking " .. (config.options.provider.model or "model"))
  elseif ok_model then
    vim.health.ok(message)
  elseif level == "warn" then
    vim.health.warn(message or "model check warning")
  else
    vim.health.error(message or "model check failed")
  end
end

return M
