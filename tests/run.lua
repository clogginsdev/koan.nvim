local source = debug.getinfo(1, "S").source:sub(2)
local tests_dir = vim.fn.fnamemodify(source, ":p:h")
local root_dir = vim.fn.fnamemodify(tests_dir, ":h")

package.path = root_dir
  .. "/lua/?.lua;"
  .. root_dir
  .. "/lua/?/init.lua;"
  .. tests_dir
  .. "/?.lua;"
  .. package.path

local files = vim.fn.glob(tests_dir .. "/test_*.lua", false, true)
table.sort(files)

local passed = 0
local failed = 0

for _, path in ipairs(files) do
  local file = vim.fn.fnamemodify(path, ":t")
  local ok_load, suite = pcall(dofile, path)
  if not ok_load or type(suite) ~= "table" then
    failed = failed + 1
    io.write(string.format("FAIL %s <load>: %s\n", file, tostring(suite)))
  else
    local names = vim.tbl_keys(suite)
    table.sort(names)
    for _, name in ipairs(names) do
      local ok, err = pcall(suite[name])
      if ok then
        passed = passed + 1
        io.write(string.format("ok %s %s\n", file, name))
      else
        failed = failed + 1
        io.write(string.format("FAIL %s %s: %s\n", file, name, tostring(err)))
      end
    end
  end
end

io.write(string.format("\nSummary: %d passed, %d failed\n", passed, failed))
if failed > 0 then
  os.exit(1)
end
os.exit(0)
