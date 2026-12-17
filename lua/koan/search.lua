local config = require("koan.config")

local M = {}

local EXA_URL = "https://api.exa.ai/search"
local MISS_TTL = 24 * 60 * 60
local DEVNULL = vim.fn.has("win32") == 1 and "NUL" or "/dev/null"

local cache_data = nil
local cache_loaded_path = nil

local function api_key()
  local cfg = config.options.search
  if type(cfg) ~= "table" or cfg.provider ~= "exa" then
    return nil
  end
  local env = cfg.api_key_env
  local key = (type(env) == "string" and env ~= "") and os.getenv(env) or nil
  return (key and key ~= "") and key or nil
end

local function parse_status(stdout)
  local code = vim.trim(stdout or ""):match("(%d%d%d)$")
  local num = code and tonumber(code) or nil
  return (num and num >= 100) and num or nil
end

local function parse_http_response(stdout)
  stdout = stdout or ""
  local body, code = stdout:match("^(.*)\n(%d%d%d)$")
  if not code then
    return stdout, parse_status(stdout)
  end
  return body, tonumber(code)
end

local function split_host_path(rest, strict)
  local authority, tail = rest:match("^([^/%?#]+)(.*)$")
  if not authority or authority:find("@", 1, true) or authority:find("\\", 1, true) then
    return nil, nil
  end
  local host, port = authority:match("^([^:]+):?(.*)$")
  if not host or host == "" or (strict and port ~= "" and not port:match("^%d+$")) then
    return nil, nil
  end
  local path = ((tail or ""):match("^([^?#]*)") or ""):gsub("/+$", "")
  if strict and (path:find("/%.%./") or path:match("/%.%.$")) then
    return nil, nil
  end
  return host:lower():gsub("^www%.", ""), path
end

local function parse_url(url)
  if type(url) ~= "string" then
    return nil, nil
  end
  local s = vim.trim(url)
  local scheme, rest = s:match("^([%a][%w%+%-%.]*)://(.+)$")
  if not scheme or (scheme:lower() ~= "http" and scheme:lower() ~= "https") or s:find("%s") then
    return nil, nil
  end
  return split_host_path(rest, true)
end

local function normalize_entry(entry)
  if type(entry) ~= "string" then
    return nil, nil
  end
  local s = vim.trim(entry):gsub("^[Hh][Tt][Tt][Pp][Ss]?://", "")
  if s == "" then
    return nil, nil
  end
  return split_host_path(s, false)
end

local function normalize_domains(entries)
  local out = {}
  for _, entry in ipairs(entries or {}) do
    if type(entry) == "string" then
      local s = (vim.trim(entry):gsub("^[Hh][Tt][Tt][Pp][Ss]?://", ""):match("^([^?#]*)") or ""):gsub("/+$", "")
      if s ~= "" then
        out[#out + 1] = s
      end
    end
  end
  return out
end

function M.enabled()
  return api_key() ~= nil
end

function M.trusted_for(filetype)
  if type(filetype) ~= "string" or filetype == "" then
    return {}
  end
  local trusted = type(config.options.search) == "table" and config.options.search.trusted or nil
  local list = type(trusted) == "table" and (trusted[filetype] or trusted[filetype:lower()]) or nil
  return type(list) == "table" and list or {}
end

function M.matches_trusted(url, entries)
  if type(entries) ~= "table" or #entries == 0 then
    return false
  end
  local uhost, upath = parse_url(url)
  if not uhost then
    return false
  end
  for _, entry in ipairs(entries) do
    local ehost, epath = normalize_entry(entry)
    if ehost and uhost == ehost then
      if epath == "" or upath == epath or vim.startswith(upath, epath .. "/") then
        return true
      end
    end
  end
  return false
end

function M.cache_path()
  return vim.fn.stdpath("cache") .. "/koan/docs.json"
end

function M.cache_key(topic, filetype)
  local t = vim.trim(tostring(topic or "")):lower():gsub("%s+", " ")
  if t == "" then
    return nil
  end
  return vim.trim(tostring(filetype or "")):lower() .. "::" .. t
end

local function load_cache()
  local path = M.cache_path()
  if cache_data ~= nil and cache_loaded_path == path then
    return cache_data
  end
  cache_loaded_path = path
  cache_data = {}
  if vim.fn.filereadable(path) == 1 then
    local ok_r, lines = pcall(vim.fn.readfile, path)
    if ok_r and type(lines) == "table" then
      local ok_j, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
      if ok_j and type(decoded) == "table" then
        cache_data = decoded
      end
    end
  end
  return cache_data
end

local function save_cache()
  local path = M.cache_path()
  pcall(vim.fn.mkdir, vim.fn.fnamemodify(path, ":h"), "p")
  pcall(vim.fn.writefile, { vim.json.encode(cache_data or {}) }, path, "b")
end

function M.cache_get(key)
  local entry = key and load_cache()[key] or nil
  if type(entry) ~= "table" then
    return false, nil
  end
  if entry.hit == true and type(entry.url) == "string" and entry.url ~= "" then
    return true, {
      url = entry.url,
      title = entry.title ~= vim.NIL and entry.title or nil,
      highlight = entry.highlight ~= vim.NIL and entry.highlight or nil,
    }
  end
  if entry.hit == false then
    if os.time() - (tonumber(entry.cached_at) or 0) < MISS_TTL then
      return true, nil
    end
    load_cache()[key] = nil
    save_cache()
  end
  return false, nil
end

function M.cache_set(key, value)
  if not key then
    return
  end
  local data = load_cache()
  if type(value) == "table" and type(value.url) == "string" and value.url ~= "" then
    data[key] = { hit = true, url = value.url, title = value.title, highlight = value.highlight, cached_at = os.time() }
  else
    data[key] = { hit = false, cached_at = os.time() }
  end
  save_cache()
end

function M.clear_cache()
  cache_data = nil
  cache_loaded_path = nil
  pcall(os.remove, M.cache_path())
end

-- All links in one answer share a deadline, including fallbacks and search.
local function deadline(callback, fallback)
  local search = config.options.search
  local seconds = type(search) == "table" and tonumber(search.timeout_seconds) or nil
  local ms = math.max(1, math.floor((seconds or 4) * 1000))
  local expires = vim.uv.hrtime() + ms * 1000000
  local jobs, timer = {}, nil
  local scope = {}

  function scope.stop()
    if not jobs then
      return
    end
    if not timer:is_closing() then
      timer:close()
    end
    for job in pairs(jobs) do
      pcall(job.kill, job, 15)
    end
    jobs = nil
  end

  function scope.finish(...)
    if jobs then
      scope.stop()
      callback(...)
    end
  end

  timer = vim.defer_fn(function()
    if jobs then
      scope.finish(fallback())
    end
  end, ms)

  function scope.run(args, opts, done, cleanup)
    local remaining = (expires - vim.uv.hrtime()) / 1e9
    if not jobs or remaining <= 0 then
      if cleanup then cleanup() end
      return
    end
    local timeout = string.format("%.3f", math.max(0.001, remaining))
    local curl = { "curl", "-sS", "--connect-timeout", timeout, "--max-time", timeout }
    local job
    job = vim.system(vim.list_extend(curl, args), opts, function(res)
      if cleanup then cleanup() end
      vim.schedule(function()
        if jobs then
          if job then jobs[job] = nil end
          if vim.uv.hrtime() < expires then
            done(res)
          end
        end
      end)
    end)
    if job then jobs[job] = true end
  end
  return scope
end

local function check_args(method, url)
  local args = method == "HEAD" and { "-I" } or { "-X", "GET" }
  vim.list_extend(args, { "-o", DEVNULL, "-w", "\n%{http_code}", "--", url })
  return args
end

function M.check_url(url, callback, scope)
  if not scope then
    scope = deadline(callback, function() return false, nil, "transport" end)
    M.check_url(url, scope.finish, scope)
    return scope
  end
  if type(url) ~= "string" or vim.trim(url) == "" then
    callback(false, nil, "invalid")
    return
  end
  local function run_get()
    scope.run(check_args("GET", url), { text = true }, function(res)
      local status = res.code == 0 and parse_status(res.stdout) or nil
      if status and status >= 200 and status < 400 then
        callback(true, status)
      elseif res.code ~= 0 or not status then
        callback(false, nil, "transport")
      else
        callback(false, status)
      end
    end)
  end
  scope.run(check_args("HEAD", url), { text = true }, function(res)
    local status = res.code == 0 and parse_status(res.stdout) or nil
    if status and status >= 200 and status < 400 then
      callback(true, status)
    elseif res.code ~= 0 or not status or status == 405 or status == 501 then
      run_get()
    else
      callback(false, status)
    end
  end)
end

local function parse_exa_results(decoded)
  local out = {}
  if type(decoded) ~= "table" or type(decoded.results) ~= "table" then
    return out
  end
  for _, item in ipairs(decoded.results) do
    local url = type(item) == "table" and type(item.url) == "string" and vim.trim(item.url) or ""
    if url ~= "" then
      local title = type(item.title) == "string" and vim.trim(item.title) or ""
      local highlight = nil
      for _, h in ipairs(type(item.highlights) == "table" and item.highlights or {}) do
        if type(h) == "string" and vim.trim(h) ~= "" then
          highlight = vim.trim(h)
          break
        end
      end
      out[#out + 1] = { url = url, title = title ~= "" and title or nil, highlight = highlight }
    end
  end
  return out
end

function M.search_exa(query, include_domains, callback, scope)
  if not scope then
    scope = deadline(callback, function() return "offline" end)
    M.search_exa(query, include_domains, scope.finish, scope)
    return scope
  end
  local key = api_key()
  if not key then
    callback(nil, nil, {})
    return
  end
  local auth = 'header = "Authorization: Bearer ' .. key .. '"\n'
  local domains = normalize_domains(include_domains)

  local function run(search_type)
    local body = { query = query, type = search_type, numResults = 3, contents = { highlights = true } }
    if #domains > 0 then
      body.includeDomains = domains
    end
    local body_path = vim.fn.tempname()
    vim.fn.writefile({ vim.json.encode(body) }, body_path, "b")
    local args = {
      "-X", "POST", EXA_URL, "-H", "Content-Type: application/json",
      "-w", "\n%{http_code}", "-K", "-", "--data-binary", "@" .. body_path,
    }
    scope.run(args, { text = true, stdin = auth }, function(res)
      if res.code ~= 0 then
        callback("offline", nil, nil)
        return
      end
      local raw, status = parse_http_response(res.stdout)
      if not status or status < 200 or status >= 300 then
        callback("HTTP " .. tostring(status or 0), nil, nil)
        return
      end
      local ok, decoded = pcall(vim.json.decode, raw)
      if not ok or type(decoded) ~= "table" then
        callback("bad json", nil, nil)
        return
      end
      local items = parse_exa_results(decoded)
      if #items == 0 and search_type == "lite" then
        run("auto")
        return
      end
      callback(nil, items[1], items)
    end, function()
      pcall(os.remove, body_path)
    end)
  end

  run("lite")
end

local function is_transient(status, err)
  return err == "transport" or status == 429
end

function M.lookup(opts, callback, scope)
  if not scope then
    scope = deadline(callback, function() return nil end)
    M.lookup(opts, scope.finish, scope)
    return scope
  end
  opts = opts or {}
  local topic = vim.trim(opts.topic or "")
  local filetype = vim.trim(opts.filetype or "")
  local model_url = type(opts.url) == "string" and vim.trim(opts.url) or ""
  local given_title = type(opts.title) == "string" and vim.trim(opts.title) or ""
  given_title = given_title ~= "" and given_title or nil

  local key = M.cache_key(topic ~= "" and topic or model_url, filetype)
  local found, cached = M.cache_get(key)
  if found then
    callback(cached)
    return
  end

  local trusted = M.trusted_for(filetype)
  local had_transient = false

  local function finish_miss()
    if not had_transient then
      M.cache_set(key, nil)
    end
    callback(nil)
  end

  local function run_exa()
    if not M.enabled() or #trusted == 0 or topic == "" then
      finish_miss()
      return
    end
    M.search_exa(topic, trusted, function(err, _, items)
      if err then
        callback(nil)
        return
      end
      items = items or {}
      local function next_item(idx)
        if idx > #items then
          finish_miss()
          return
        end
        local item = items[idx]
        if not M.matches_trusted(item.url, trusted) then
          next_item(idx + 1)
          return
        end
        M.check_url(item.url, function(live, status, check_err)
          if live then
            local res = { url = item.url, title = item.title, highlight = item.highlight }
            M.cache_set(key, res)
            callback(res)
            return
          end
          had_transient = had_transient or is_transient(status, check_err)
          next_item(idx + 1)
        end, scope)
      end
      next_item(1)
    end, scope)
  end

  if model_url ~= "" and #trusted > 0 and M.matches_trusted(model_url, trusted) then
    M.check_url(model_url, function(live, status, check_err)
      if live then
        local res = { url = model_url, title = given_title, highlight = nil }
        M.cache_set(key, res)
        callback(res)
        return
      end
      had_transient = had_transient or is_transient(status, check_err)
      run_exa()
    end, scope)
    return
  end

  run_exa()
end

local function unbalanced(s, open_pat, close_pat)
  local _, opens = s:gsub(open_pat, "")
  local _, closes = s:gsub(close_pat, "")
  return closes > opens
end

local function trim_url_end(s)
  while #s > 0 do
    local last = s:sub(-1)
    if last:match("[.,;:!?'\"`]") or (last == ")" and unbalanced(s, "%(", "%)")) or (last == "]" and unbalanced(s, "%[", "%]")) then
      s = s:sub(1, -2)
    else
      break
    end
  end
  return s
end

function M.extract_urls(text)
  local tokens = {}
  if type(text) ~= "string" or text == "" then
    return tokens
  end
  local pos = 1
  while pos <= #text do
    local ms, me, mlabel, murl = text:find("%[([^%]\n]+)%]%((https?://[^%s%)\n]+)%)", pos)
    if ms then
      local _, opens = murl:gsub("%(", "")
      local _, closes = murl:gsub("%)", "")
      while opens > closes and text:sub(me + 1, me + 1) == ")" do
        murl, me, closes = murl .. ")", me + 1, closes + 1
      end
    end
    local as, ae, aurl = text:find("<(https?://[^%s>\n]+)>", pos)
    local bs, be = text:find("https?://[^%s<>\"'`\n]+", pos)
    local burl = bs and trim_url_end(text:sub(bs, be)) or nil
    if burl then
      be = bs + #burl - 1
    end
    local best = ms and { kind = "markdown", s = ms, e = me, url = murl, label = mlabel } or nil
    if as and (not best or as < best.s) then
      best = { kind = "angle", s = as, e = ae, url = aurl }
    end
    if bs and burl ~= "" and (not best or bs < best.s) then
      best = { kind = "plain", s = bs, e = be, url = burl }
    end
    if not best then
      break
    end
    tokens[#tokens + 1] = best
    pos = best.e + 1
  end
  return tokens
end

local function strip_link(before, text, pos, first)
  local start, open = before:match("()([%(%[])[ \t]*$")
  local _, finish, close = text:find("^[ \t]*([%)%]])", pos)
  if (open == "(" and close == ")") or (open == "[" and close == "]") then
    before, pos = before:sub(1, start - 1), finish + 1
  end
  local next_char = text:sub(pos, pos)
  if next_char == "" or next_char:match("[%s%.,;:!?]") then
    before = before:gsub("[ \t]+$", "")
  end
  if (first and before == "") or before:sub(-1) == "\n" then
    pos = text:match("^[ \t]*()", pos)
  end
  return before, pos
end

local function rewrite_text(text, tokens, decisions)
  local parts, pos = {}, 1
  for _, tok in ipairs(tokens) do
    local before = text:sub(pos, tok.s - 1)
    pos = tok.e + 1
    local d = decisions[tok.url]
    if type(d) == "string" and d ~= "" then
      parts[#parts + 1] = before
      if d == tok.url then
        parts[#parts + 1] = text:sub(tok.s, tok.e)
      elseif tok.kind == "markdown" then
        parts[#parts + 1] = "[" .. tok.label .. "](" .. d .. ")"
      elseif tok.kind == "angle" then
        parts[#parts + 1] = "<" .. d .. ">"
      else
        parts[#parts + 1] = d
      end
    elseif tok.kind == "markdown" then
      parts[#parts + 1] = before .. tok.label
    else
      parts[#parts + 1], pos = strip_link(before, text, pos, #parts == 0)
    end
  end
  if pos <= #text then
    parts[#parts + 1] = text:sub(pos)
  end
  return table.concat(parts)
end

function M.verify_text(text, opts, callback)
  text, opts = text or "", opts or {}
  local tokens = M.extract_urls(text)
  local decisions = {}
  local function result()
    return rewrite_text(text, tokens, decisions)
  end
  if #tokens == 0 then
    if not opts.always_search then
      callback(text)
      return
    end
    return M.lookup({ topic = opts.topic, filetype = opts.filetype }, function(hit)
      if hit and hit.url then
        local sep = vim.trim(text) == "" and "" or "\n\n"
        callback(text:gsub("%s+$", "") .. sep .. hit.url)
      else
        callback(text)
      end
    end)
  end

  local scope = deadline(callback, result)
  local unique, seen = {}, {}
  for _, tok in ipairs(tokens) do
    if not seen[tok.url] then
      seen[tok.url] = true
      unique[#unique + 1] = tok.url
    end
  end

  local trusted = M.trusted_for(opts.filetype)
  local remaining = #unique
  local function one_done()
    remaining = remaining - 1
    if remaining == 0 then
      scope.finish(result())
    end
  end

  M.lookup({ topic = opts.topic, filetype = opts.filetype, url = unique[1] }, function(hit)
    decisions[unique[1]] = (hit and hit.url) or false
    one_done()
  end, scope)

  for i = 2, #unique do
    local u = unique[i]
    if #trusted > 0 and M.matches_trusted(u, trusted) then
      M.check_url(u, function(live)
        decisions[u] = live and u or false
        one_done()
      end, scope)
    else
      decisions[u] = false
      one_done()
    end
  end
  return scope
end

return M
