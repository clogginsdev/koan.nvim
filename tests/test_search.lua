local h = require("helpers")
local config = require("koan.config")
local health = require("koan.health")
local provider = require("koan.provider")
local search = require("koan.search")

local T = {}

local function with_env(var, val, fn)
  local prev = vim.env[var]
  vim.env[var] = val
  local ok, err = pcall(fn)
  vim.env[var] = prev
  if not ok then
    error(err)
  end
end

local function wait_done(flag)
  h.ok(vim.wait(1000, flag, 5), "timed out waiting for scheduled callback")
end

local function with_temp_cache(fn)
  local orig_cache_path = search.cache_path
  local dir = vim.fn.tempname()
  local path = dir .. "/docs.json"
  search.cache_path = function()
    return path
  end
  search.clear_cache()

  local ok, err = pcall(fn, path, dir)

  search.clear_cache()
  search.cache_path = orig_cache_path
  pcall(vim.fn.delete, dir, "rf")
  if not ok then
    error(err)
  end
end

local function read_posted_body(args)
  for _, a in ipairs(args) do
    if type(a) == "string" and vim.startswith(a, "@") then
      local lines = vim.fn.readfile(a:sub(2))
      return vim.json.decode(table.concat(lines, "\n"))
    end
  end
  return nil
end

function T.trusted_matching_and_normalizing()
  config.setup()
  h.eq(search.trusted_for("lua"), {
    "www.lua.org/manual/5.4",
    "www.lua.org/manual/5.5",
    "lua.org/manual/5.4",
    "lua.org/manual/5.5",
  })
  h.eq(search.trusted_for("vim"), { "neovim.io/doc", "www.lua.org/manual" })
  h.eq(search.trusted_for("unknownft"), {})
  h.eq(search.trusted_for(""), {})

  local lua_entries = search.trusted_for("lua")
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.4/manual.html", lua_entries), true)
  h.eq(
    search.matches_trusted("https://www.lua.org/manual/5.4/manual.html#pdf-string.format", lua_entries),
    true
  )
  h.eq(search.matches_trusted("https://lua.org/manual/5.4/manual.html", lua_entries), true)
  h.eq(search.matches_trusted("https://lua.org/manual/5.5/manual.html", lua_entries), true)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.5/manual.html", lua_entries), true)
  h.eq(search.matches_trusted("HTTPS://WWW.LUA.ORG/manual/5.4", lua_entries), true)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.4/", lua_entries), true)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.4?v=5.4", lua_entries), true)

  h.eq(search.matches_trusted("https://www.lua.org/manual/5.1/errata.html", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.0/manual.html", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.40", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.40/manual.html", lua_entries), false)
  h.eq(search.matches_trusted("https://neovim.io/doc/user/lua/", lua_entries), false)
  h.eq(search.matches_trusted("https://www.neovim.io/doc/user/lua.html", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual-extra/page.html", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/pil/1.html", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.4/../5.1/manual.html", lua_entries), false)
  h.eq(search.matches_trusted("https://evil.com/www.lua.org/manual/5.4", lua_entries), false)
  h.eq(search.matches_trusted("https://lua.org.evil.com/manual/5.4", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org@evil.com/manual/5.4", lua_entries), false)
  h.eq(search.matches_trusted("javascript:alert(1)", lua_entries), false)
  h.eq(search.matches_trusted("ftp://www.lua.org/manual/5.4", lua_entries), false)
  h.eq(search.matches_trusted("https://www.lua.org/manual/5.4", {}), false)
  h.eq(search.matches_trusted("https://www.neovim.io/doc/user/lua.html", search.trusted_for("vim")), true)

  h.eq(
    search.matches_trusted("https://docs.example.com/guide/start", { "https://docs.example.com/guide/" }),
    true
  )
  h.eq(
    search.matches_trusted("https://docs.example.com/other/start", { "https://docs.example.com/guide/" }),
    false
  )
end

function T.check_url_head_redirects_and_get_fallback()
  local orig_system = vim.system
  local calls = {}

  local ok, err = pcall(function()
    local next_handlers = {}
    vim.system = function(args, opts, on_exit)
      calls[#calls + 1] = { args = args, opts = opts }
      local fn = table.remove(next_handlers, 1)
      on_exit(fn(args))
      return { kill = function() end }
    end

    next_handlers = {
      function()
        return { code = 0, stdout = "\n301" }
      end,
    }
    local done, live, status
    search.check_url("https://www.lua.org/manual/5.4/", function(ok_u, st)
      live, status, done = ok_u, st, true
    end)
    wait_done(function()
      return done
    end)
    h.eq(live, true)
    h.eq(status, 301)
    h.eq(#calls, 1)
    h.ok(vim.tbl_contains(calls[1].args, "-I"))
    h.ok(not vim.tbl_contains(calls[1].args, "-L"), "must not follow redirects")

    calls = {}
    next_handlers = {
      function()
        return { code = 0, stdout = "\n405" }
      end,
      function()
        return { code = 0, stdout = "\n200" }
      end,
    }
    done, live, status = false, nil, nil
    search.check_url("https://docs.python.org/3/", function(ok_u, st)
      live, status, done = ok_u, st, true
    end)
    wait_done(function()
      return done
    end)
    h.eq(live, true)
    h.eq(status, 200)
    h.eq(#calls, 2, "405 HEAD must fall back to GET")
    h.ok(vim.tbl_contains(calls[1].args, "-I"))
    h.ok(vim.tbl_contains(calls[2].args, "GET"))

    calls = {}
    next_handlers = {
      function()
        return { code = 0, stdout = "\n404" }
      end,
    }
    done, live, status = false, nil, nil
    search.check_url("https://docs.python.org/3/missing", function(ok_u, st)
      live, status, done = ok_u, st, true
    end)
    wait_done(function()
      return done
    end)
    h.eq(live, false)
    h.eq(status, 404)
    h.eq(#calls, 1, "404 HEAD should not fall back to GET")

    calls = {}
    next_handlers = {
      function()
        return { code = 28, stdout = "" }
      end,
      function()
        return { code = 0, stdout = "\n200" }
      end,
    }
    done, live, status = false, nil, nil
    search.check_url("https://neovim.io/doc/user/", function(ok_u, st)
      live, status, done = ok_u, st, true
    end)
    wait_done(function()
      return done
    end)
    h.eq(live, true)
    h.eq(#calls, 2, "curl error on HEAD must fall back to GET")
  end)

  vim.system = orig_system
  if not ok then
    error(err)
  end
end

function T.search_exa_lite_retry_auto_and_auth_via_stdin()
  config.setup()
  local orig_system = vim.system
  local bodies = {}
  local calls = {}

  vim.system = function(args, opts, on_exit)
    bodies[#bodies + 1] = read_posted_body(args)
    calls[#calls + 1] = { args = args, opts = opts }
    if #calls == 1 then
      on_exit({ code = 0, stdout = '{"results":[]}\n200' })
    else
      on_exit({
        code = 0,
        stdout = vim.json.encode({
          results = {
            {
              url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format",
              title = "Lua 5.4 Reference Manual",
              highlights = { "Returns a formatted version of its variable number of arguments." },
            },
          },
        }) .. "\n200",
      })
    end
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_env("EXA_API_KEY", "exa-secret-stub", function()
      local done, got_err, first, items
      search.search_exa("string.format", { "https://www.lua.org/manual/" }, function(e, f, all)
        got_err, first, items, done = e, f, all, true
      end)
      wait_done(function()
        return done
      end)

      h.eq(got_err, nil)
      h.eq(#calls, 2, "empty lite results must retry once with auto")
      h.eq(bodies[1].type, "lite")
      h.eq(bodies[1].numResults, 3)
      h.eq(bodies[1].includeDomains, { "www.lua.org/manual" })
      h.eq(bodies[1].contents, { highlights = true })
      h.eq(bodies[2].type, "auto")

      for _, c in ipairs(calls) do
        local joined = table.concat(c.args, " ")
        h.ok(not joined:find("exa-secret-stub", 1, true), "API key must never appear in argv")
        h.ok(not joined:find("Bearer", 1, true), "Bearer must never appear in argv")
        h.ok(vim.tbl_contains(c.args, "-K"))
        h.ok(type(c.opts.stdin) == "string" and c.opts.stdin:find("Authorization: Bearer ", 1, true) ~= nil)
      end

      h.eq(first.url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
      h.eq(first.title, "Lua 5.4 Reference Manual")
      h.eq(first.highlight, "Returns a formatted version of its variable number of arguments.")
      h.eq(#items, 1)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.lookup_order_trusted_live_skips_exa_and_dead_or_untrusted_uses_exa()
  config.setup()
  local orig_system = vim.system

  local ok, err = pcall(function()
    with_temp_cache(function()
      with_env("EXA_API_KEY", "exa-secret-stub", function()
        local calls = {}
        vim.system = function(args, opts, on_exit)
          calls[#calls + 1] = { args = args, opts = opts }
          local joined = table.concat(args, " ")
          if joined:find("api.exa.ai", 1, true) then
            on_exit({
              code = 0,
              stdout = vim.json.encode({
                results = {
                  { url = "https://evil.example/not-trusted", title = "Bad" },
                  { url = "https://www.lua.org/manual/5.4/dead.html", title = "Dead" },
                  {
                    url = "https://www.lua.org/manual/5.4/manual.html#pdf-pairs",
                    title = "Lua 5.4 · pairs",
                    highlights = { "If t has a metamethod __pairs, calls it." },
                  },
                },
              }) .. "\n200",
            })
          elseif joined:find("dead.html", 1, true) then
            on_exit({ code = 0, stdout = "\n404" })
          else
            on_exit({ code = 0, stdout = "\n200" })
          end
          return { kill = function() end }
        end

        local done, hit
        search.lookup({
          topic = "string.format",
          filetype = "lua",
          url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format",
          title = "Lua manual",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
        h.eq(hit.title, "Lua manual")
        h.eq(#calls, 1, "trusted live model URL must skip Exa")
        h.ok(not table.concat(calls[1].args, " "):find("api.exa.ai", 1, true))

        calls = {}
        done, hit = false, nil
        search.lookup({
          topic = "pairs iteration",
          filetype = "lua",
          url = "https://random-blog.example/lua-pairs",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html#pdf-pairs")
        h.eq(hit.title, "Lua 5.4 · pairs")
        h.eq(hit.highlight, "If t has a metamethod __pairs, calls it.")
        h.eq(#calls, 3, "untrusted URL goes to Exa, checks dead hit, then verifies live hit")

        calls = {}
        done, hit = false, nil
        search.lookup({
          topic = "dead trusted url",
          filetype = "lua",
          url = "https://www.lua.org/manual/5.4/dead.html",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html#pdf-pairs")
        h.ok(table.concat(calls[2].args, " "):find("api.exa.ai", 1, true), "dead model URL must fall back to Exa")
      end)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.cache_hit_miss_and_transient_error_behavior()
  config.setup()
  local orig_system = vim.system

  local ok, err = pcall(function()
    with_temp_cache(function(cache_file)
      local calls = 0
      vim.system = function(args, _, on_exit)
        calls = calls + 1
        local joined = table.concat(args, " ")
        if joined:find("api.exa.ai", 1, true) then
          on_exit({ code = 0, stdout = '{"error":"rate limit"}\n429' })
        else
          on_exit({ code = 0, stdout = "\n200" })
        end
        return { kill = function() end }
      end

      with_env("EXA_API_KEY", nil, function()
        local done, hit
        search.lookup({
          topic = "  String.Format  ",
          filetype = "lua",
          url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
        h.eq(calls, 1)
        h.eq(vim.fn.filereadable(cache_file), 1, "cache file must be written to disk")

        done, hit = false, nil
        search.lookup({
          topic = "string.format",
          filetype = "LUA",
          url = "https://www.lua.org/manual/5.4/manual.html#pdf-string.format",
        }, function(res)
          hit, done = res, true
        end)
        h.eq(done, true, "cache hit should return immediately")
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
        h.eq(calls, 1, "cache hit must avoid a second HEAD or Exa call")

        done, hit = false, "sentinel"
        search.lookup({
          topic = "rejected topic",
          filetype = "lua",
          url = "https://untrusted.example/foo",
        }, function(res)
          hit, done = res, true
        end)
        h.eq(done, true)
        h.eq(hit, nil)
        h.eq(calls, 1, "no Exa key must skip search silently")

        local found_miss, val_miss = search.cache_get(search.cache_key("rejected topic", "lua"))
        h.eq(found_miss, true, "completed miss should be cached")
        h.eq(val_miss, nil)

        local copy_file = cache_file .. ".copy"
        vim.fn.writefile(vim.fn.readfile(cache_file, "b"), copy_file, "b")
        local orig_path = search.cache_path
        search.cache_path = function()
          return copy_file
        end
        local found_disk, disk_val = search.cache_get(search.cache_key("string.format", "lua"))
        h.eq(found_disk, true, "disk cache must reload saved hit")
        h.eq(disk_val.url, "https://www.lua.org/manual/5.4/manual.html#pdf-string.format")
        local found_disk_miss, disk_miss = search.cache_get(search.cache_key("rejected topic", "lua"))
        h.eq(found_disk_miss, true, "disk cache must reload saved miss")
        h.eq(disk_miss, nil)
        search.cache_path = orig_path
        pcall(os.remove, copy_file)
      end)

      with_env("EXA_API_KEY", "exa-secret-stub", function()
        local before = calls
        local done, hit = false, "sentinel"
        search.lookup({
          topic = "rate limited topic",
          filetype = "lua",
          url = "https://untrusted.example/foo",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit, nil)
        h.eq(calls, before + 1)

        local found_after_429 = search.cache_get(search.cache_key("rate limited topic", "lua"))
        h.eq(found_after_429, false, "429 auth/rate-limit error must not be cached")
      end)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.no_exa_key_skips_silently_and_health_reports_search_status()
  config.setup()
  local orig_health = vim.health
  local orig_check_models = provider.check_models
  local oks, infos, warns, errors = {}, {}, {}, {}

  vim.health = {
    start = function() end,
    ok = function(m)
      oks[#oks + 1] = m
    end,
    info = function(m)
      infos[#infos + 1] = m
    end,
    warn = function(m)
      warns[#warns + 1] = m
    end,
    error = function(m)
      errors[#errors + 1] = m
    end,
  }
  provider.check_models = function(cb)
    cb(true, "subq-savant-1.4 is available", "ok")
  end

  local ok, err = pcall(function()
    with_env("EXA_API_KEY", nil, function()
      h.eq(search.enabled(), false)
      health.check()
      h.eq(#errors, 0, "missing EXA_API_KEY must not error health")
      h.ok(
        table.concat(infos, "\n"):find("docs search is off (no EXA_API_KEY)", 1, true) ~= nil,
        "health should report docs search off via info"
      )
    end)

    oks, infos, warns, errors = {}, {}, {}, {}
    with_env("EXA_API_KEY", "exa-secret-stub", function()
      h.eq(search.enabled(), true)
      health.check()
      h.eq(#errors, 0)
      h.ok(
        table.concat(oks, "\n"):find("docs search is on (Exa)", 1, true) ~= nil,
        "health should report docs search on via ok"
      )
    end)
  end)

  vim.health = orig_health
  provider.check_models = orig_check_models
  config.setup()
  if not ok then
    error(err)
  end
end

function T.expired_miss_retries_and_offline_or_401_not_cached()
  config.setup()
  local orig_system = vim.system

  local ok, err = pcall(function()
    with_temp_cache(function(cache_file)
      local calls = 0
      local mode = "offline"
      vim.system = function(args, _, on_exit)
        calls = calls + 1
        local joined = table.concat(args, " ")
        if joined:find("api.exa.ai", 1, true) then
          if mode == "401" then
            on_exit({ code = 0, stdout = '{"error":"unauthorized"}\n401' })
          else
            on_exit({
              code = 0,
              stdout = vim.json.encode({
                results = {
                  { url = "https://www.lua.org/manual/5.4/manual.html", title = "Lua 5.4" },
                },
              }) .. "\n200",
            })
          end
        elseif mode == "offline" then
          on_exit({ code = 7, stdout = "" })
        else
          on_exit({ code = 0, stdout = "\n200" })
        end
        return { kill = function() end }
      end

      with_env("EXA_API_KEY", nil, function()
        local done, hit = false, "sentinel"
        search.lookup({
          topic = "offline check",
          filetype = "lua",
          url = "https://www.lua.org/manual/5.4/manual.html",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit, nil)
        h.eq(search.cache_get(search.cache_key("offline check", "lua")), false, "offline HEAD/GET must not cache")

        mode = "live"
        done, hit = false, nil
        search.lookup({
          topic = "offline check",
          filetype = "lua",
          url = "https://www.lua.org/manual/5.4/manual.html",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html")
      end)

      with_env("EXA_API_KEY", "exa-secret-stub", function()
        mode = "401"
        local done, hit = false, "sentinel"
        search.lookup({
          topic = "auth fail topic",
          filetype = "lua",
          url = "https://untrusted.example/x",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit, nil)
        h.eq(search.cache_get(search.cache_key("auth fail topic", "lua")), false, "401 error must not cache")

        local expired_file = cache_file .. ".expired"
        local expired_key = search.cache_key("old miss", "lua")
        vim.fn.mkdir(vim.fn.fnamemodify(expired_file, ":h"), "p")
        vim.fn.writefile(
          { vim.json.encode({ [expired_key] = { hit = false, cached_at = os.time() - (25 * 3600) } }) },
          expired_file,
          "b"
        )
        local orig_path = search.cache_path
        search.cache_path = function()
          return expired_file
        end
        local found_old = search.cache_get(expired_key)
        h.eq(found_old, false, "miss older than 24h must expire")

        mode = "live"
        done, hit = false, nil
        search.lookup({
          topic = "old miss",
          filetype = "lua",
          url = "https://untrusted.example/y",
        }, function(res)
          hit, done = res, true
        end)
        wait_done(function()
          return done
        end)
        h.eq(hit.url, "https://www.lua.org/manual/5.4/manual.html")
        search.cache_path = orig_path
        pcall(os.remove, expired_file)
      end)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.verify_text_handles_multiple_urls_and_punctuation()
  config.setup()
  local orig_system = vim.system

  vim.system = function(args, _, on_exit)
    local joined = table.concat(args, " ")
    if joined:find("www.lua.org/manual", 1, true) then
      on_exit({ code = 0, stdout = "\n200" })
    else
      on_exit({ code = 0, stdout = "\n404" })
    end
    return { kill = function() end }
  end

  local ok, err = pcall(function()
    with_temp_cache(function()
      with_env("EXA_API_KEY", nil, function()
        local done, out
        search.verify_text(
          "See (https://bad.example/foo) and https://www.lua.org/manual/5.4/manual.html#pdf-pairs.",
          { topic = "pairs", filetype = "lua", always_search = false },
          function(cleaned)
            out, done = cleaned, true
          end
        )
        wait_done(function()
          return done
        end)
        h.eq(out:find("bad.example", 1, true), nil, "untrusted URL must be stripped")
        h.ok(
          out:find("https://www.lua.org/manual/5.4/manual.html#pdf-pairs.", 1, true) ~= nil,
          "trusted live second URL and trailing period must be preserved"
        )
      end)
    end)
  end)

  vim.system = orig_system
  config.setup()
  if not ok then
    error(err)
  end
end

function T.removing_links_preserves_unrelated_delimiters_and_spacing()
  local lookup, result = search.lookup
  search.lookup = function(_, cb) cb(nil) end
  local code = "```python\ndef greet():\n    return  []\n\n\n```\nTry `greet()`"
  local links = " (https://bad.example/foo). See [docs](https://bad.example/foo) <https://bad.example/foo> here."
  search.verify_text(code .. links, {}, function(out)
    result = out
  end)
  search.lookup = lookup
  h.eq(result, code .. ". See docs here.")
end

function T.deadline_keeps_verified_links_and_drops_stalled_ones_once()
  config.setup({ timeout_seconds = 30, search = { timeout_seconds = 0.1 } })
  local system = vim.system
  local slow = "https://www.lua.org/manual/5.4/slow"
  local fast = "https://www.lua.org/manual/5.4/fast"
  local pending, result, killed
  local count = 0
  vim.system = function(args, _, cb)
    for i, arg in ipairs(args) do
      if arg == "--max-time" then
        h.ok(tonumber(args[i + 1]) <= 0.1)
      end
    end
    if args[#args] == fast then
      cb({ code = 0, stdout = "\n200" })
    elseif vim.tbl_contains(args, "-I") then
      cb({ code = 0, stdout = "\n405" })
    else
      pending = cb
      return { kill = function() killed = true end }
    end
  end
  local ok, err = pcall(with_temp_cache, function()
    search.verify_text("Read [this](" .. slow .. ") and " .. fast, { filetype = "lua" }, function(text)
      result = text
      count = count + 1
    end)
    wait_done(function() return result ~= nil end)
    h.eq(result, "Read this and " .. fast)
    h.ok(killed)
    pending({ code = 0, stdout = "\n200" })
    vim.wait(30, function() return false end)
    h.eq(count, 1)
  end)
  vim.system = system
  config.setup()
  assert(ok, err)
end

return T
