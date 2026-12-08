local h = require("helpers")

local T = {}

local function with_editor(fn)
  local job = vim.fn.jobstart({ vim.v.progpath, "--clean", "--headless", "--embed" }, { rpc = true })
  h.ok(job > 0, "could not start headless Neovim")
  local function exec(code, ...)
    return vim.rpcrequest(job, "nvim_exec_lua", code, { ... })
  end
  local function mode(expected)
    vim.wait(500, function()
      return vim.rpcrequest(job, "nvim_get_mode").mode == expected
    end, 10)
    h.eq(vim.rpcrequest(job, "nvim_get_mode").mode, expected)
  end
  local ok, err = pcall(function()
    exec("package.path = ...", package.path)
    exec([[
      sidebar = require("koan.sidebar")
      chat = require("koan.chat")
      require("koan").setup({ check_on_startup = false })
      code_win = vim.api.nvim_get_current_win()
      code_buf = vim.api.nvim_get_current_buf()
      vim.api.nvim_buf_set_lines(code_buf, 0, -1, false, { "local x = 1", "return x" })
      vim.api.nvim_win_set_cursor(code_win, { 2, 0 })
      sent = {}
      chat.send = function(thread, text, render)
        sent[#sent + 1] = text
        render(thread)
      end
      function windows()
        local result = {}
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          local buf = vim.api.nvim_win_get_buf(win)
          if vim.bo[buf].filetype == "koan" then
            result[vim.bo[buf].modifiable and "input" or "transcript"] = win
          end
        end
        return result
      end
    ]])
    fn(exec, mode)
  end)
  vim.fn.jobstop(job)
  vim.fn.jobwait({ job }, 1000)
  if not ok then
    error(err)
  end
end

function T.toggle_focuses_input_but_open_preserves_focus()
  with_editor(function(exec, mode)
    h.eq(exec("sidebar.open(); sidebar.open(); return vim.api.nvim_get_current_win() == code_win"), true)
    mode("n")
    exec("sidebar.close()")
    for _, action in ipairs({
      'vim.cmd("Koan toggle")',
      'vim.fn.maparg("<leader>pp", "n", false, true).callback()',
    }) do
      exec(action)
      h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
      mode("i")
      exec('vim.cmd("stopinsert")')
      mode("n")
      exec(action)
      h.eq(exec("return sidebar.is_open()"), false)
      h.eq(exec("return vim.api.nvim_get_current_win() == code_win"), true)
    end
  end)
end

function T.normal_ask_maps_focus_input_on_cursor_line()
  for _, suffix in ipairs({ "a", "A" }) do
    with_editor(function(exec, mode)
      exec('vim.fn.maparg("<leader>p" .. ..., "n", false, true).callback()', suffix)
      h.eq(exec("return vim.api.nvim_get_current_win() ~= code_win and vim.bo.modifiable"), true)
      mode("i")
      if suffix == "A" then
        h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
        h.eq(exec("return chat.current.selection"), {
          start_line = 2, end_line = 2, lines = { "return x" },
        })
      else
        h.eq(exec('return require("koan.ask").active()'), {
          start_line = 2, end_line = 2, busy = false,
        })
      end
    end)
  end
end

function T.transcript_insert_keys_enter_input_without_e21()
  with_editor(function(exec, mode)
    exec('sidebar.open(); vim.cmd("wincmd l")')
    h.eq(exec("return vim.api.nvim_get_current_win() == windows().transcript"), true)
    for _, key in ipairs({ "i", "a", "I", "A", "o", "O" }) do
      exec([[
        vim.api.nvim_set_current_win(windows().transcript)
        local key = ...
        local map = vim.fn.maparg(key, "n", false, true)
        assert(map.buffer == 1 and type(map.desc) == "string" and map.desc ~= "")
        if key == "i" then
          map.callback()
        else
          vim.api.nvim_input(key)
        end
      ]], key)
      mode("i")
      h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
      h.eq(exec("return vim.bo[vim.api.nvim_win_get_buf(windows().transcript)].modifiable"), false)
      exec('vim.cmd("stopinsert")')
      mode("n")
    end
  end)
end

function T.transcript_insert_opt_out_and_boolean_keymaps()
  for _, keymaps in ipairs({ { transcript_insert = false }, false, true }) do
    with_editor(function(exec)
      exec([[
        local keymaps = ...
        if type(keymaps) == "table" then
          require("koan").setup({ check_on_startup = false, keymaps = keymaps })
        else
          require("koan.config").options.keymaps = keymaps
        end
        sidebar.open()
      ]], keymaps)
      h.eq(exec([[
        local maps = vim.api.nvim_buf_get_keymap(vim.api.nvim_win_get_buf(windows().transcript), "n")
        local count = 0
        for _, map in ipairs(maps) do
          if vim.tbl_contains({ "i", "a", "I", "A", "o", "O" }, map.lhs) then
            count = count + 1
          end
        end
        return count
      ]]), type(keymaps) == "table" and 0 or 6)
    end)
  end
end

function T.sending_keeps_input_ready_for_followups()
  with_editor(function(exec, mode)
    exec([[
      sidebar.open()
      vim.api.nvim_set_current_win(windows().input)
      send_normal = vim.fn.maparg("<CR>", "n", false, true).callback
      send_insert = vim.fn.maparg("<C-s>", "i", false, true).callback
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "  Why?", "Next  " })
      send_normal()
    ]])
    h.eq(exec("return sent"), { "Why?\nNext" })
    h.eq(exec("return chat.current.bufnr == code_buf"), true)
    h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
    h.eq(exec("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), { "" })
    mode("i")

    exec('vim.api.nvim_input("Follow up")')
    h.ok(vim.wait(500, function()
      return exec("return vim.api.nvim_get_current_line()") == "Follow up"
    end, 10))
    exec([[
      insert_leaves = 0
      vim.api.nvim_create_autocmd("InsertLeave", {
        callback = function() insert_leaves = insert_leaves + 1 end,
      })
      vim.api.nvim_input("<C-s>")
    ]])
    h.ok(vim.wait(500, function()
      return exec("return #sent") == 2
    end, 10))
    h.eq(exec("return sent"), { "Why?\nNext", "Follow up" })
    h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
    h.eq(exec("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), { "" })
    mode("i")
    h.eq(exec("return insert_leaves"), 0)

    exec("send_insert()")
    mode("i")
    exec('vim.cmd("stopinsert")')
    mode("n")
    exec('vim.api.nvim_buf_set_lines(0, 0, -1, false, { "  " }); send_normal()')
    h.eq(exec("return #sent"), 2)
    h.eq(exec("return vim.api.nvim_get_current_win() == windows().input"), true)
    mode("i")

    exec('vim.cmd("stopinsert"); vim.api.nvim_set_current_win(code_win)')
    mode("n")
    exec("send_normal(); send_insert(); sidebar.submit('  Direct  ')")
    h.eq(exec("return sent"), { "Why?\nNext", "Follow up", "Direct" })
    h.eq(exec("return vim.api.nvim_get_current_win() == code_win"), true)
    mode("n")
    exec("vim.api.nvim_win_close(windows().input, true); send_normal(); send_insert()")
    h.eq(exec("return vim.api.nvim_get_current_win() == code_win"), true)
    mode("n")
  end)
end

return T
