local api = vim.api
local ns = api.nvim_create_namespace("todo")
local conceal_ns = api.nvim_create_namespace("todo.conceal")
local group = api.nvim_create_augroup("todo", { clear = true })

local marks = { todo = " ", started = "/", done = "x" }
local headers = { started = "Started", todo = "Todo", done = "Done" }

local schema = "CREATE TABLE IF NOT EXISTS tasks"
  .. " (id INTEGER PRIMARY KEY AUTOINCREMENT,"
  .. " created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),"
  .. " status TEXT NOT NULL DEFAULT 'todo' CHECK (status IN ('todo', 'started', 'done')),"
  .. " description TEXT NOT NULL);\n"

local select = "SELECT id, status, description FROM tasks"
  .. " ORDER BY CASE status WHEN 'started' THEN 0 WHEN 'todo' THEN 1 ELSE 2 END, created_at, id;"

local timers = {}
local loaded = {}

local function dir(buf)
  return vim.fs.normalize((api.nvim_buf_get_name(buf):gsub("^todo://", "")))
end

local function quote(text)
  return "'" .. text:gsub("'", "''") .. "'"
end

local function sql(d, script)
  vim.fn.mkdir(d, "p")
  local r = vim.system({ "sqlite3", "-json", d .. "/todo.db" }, { stdin = schema .. script, text = true }):wait(10000)
  if r.code ~= 0 then
    error("todo: " .. vim.trim(r.stderr or ""), 0)
  end
  if r.stdout:match("^%s*$") then
    return {}
  end
  return vim.json.decode(r.stdout)
end

local function render(tasks)
  local lines = {}
  local rows = {}
  local status
  for _, t in ipairs(tasks) do
    if t.status ~= status then
      if #lines > 0 then
        table.insert(lines, "")
      end
      table.insert(lines, "## " .. headers[t.status])
      status = t.status
    end
    table.insert(lines, ("- [%s] %s"):format(marks[t.status], (t.description:gsub("\n", " "))))
    rows[#lines - 1] = t.id
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines, rows
end

local function header(line)
  local name = line:match("^#+%s+(%a+)%s*$")
  if not name then
    return nil
  end
  name = name:lower()
  if headers[name] then
    return name
  end
end

local function parse(line, default)
  local rest = line:match("^%s*[-*] (.*)$")
  if not rest then
    return nil
  end
  local mark, text = rest:match("^%[([ xX/])%] (.*)$")
  if not mark then
    text = rest
  end
  text = text:gsub("%s+$", "")
  if text == "" then
    return nil
  end
  if mark == "/" then
    return "started", text
  end
  if mark == "x" or mark == "X" then
    return "done", text
  end
  if mark == " " then
    return "todo", text
  end
  return default or "todo", text
end

local function conceal(buf)
  api.nvim_buf_clear_namespace(buf, conceal_ns, 0, -1)
  for i, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local box, after = line:match("^%s*[-*] ()%[[ xX/]%] ()")
    if box then
      api.nvim_buf_set_extmark(buf, conceal_ns, i - 1, box - 1, { end_col = after - 1, conceal = "" })
    end
  end
end

local function set_editing(buf, on)
  local file = dir(buf) .. "/editing"
  if on then
    local f = io.open(file, "w")
    if f then
      f:close()
    end
  else
    os.remove(file)
  end
end

local function show(buf, tasks)
  local lines, rows = render(tasks)
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local ids = {}
  for row, id in pairs(rows) do
    api.nvim_buf_set_extmark(buf, ns, row, 0, { id = id, invalidate = true })
    table.insert(ids, id)
  end
  loaded[buf] = ids
  conceal(buf)
end

local function refresh(buf)
  if vim.bo[buf].modified or vim.b[buf].todo_insert then
    return
  end
  local tasks = sql(dir(buf), select)
  if not vim.deep_equal(render(tasks), api.nvim_buf_get_lines(buf, 0, -1, false)) then
    show(buf, tasks)
  end
end

local function stop(buf)
  local timer = timers[buf]
  if timer then
    timer:stop()
    timer:close()
    timers[buf] = nil
  end
end

local function start(buf)
  stop(buf)
  local timer = assert(vim.uv.new_timer())
  timer:start(
    1000,
    1000,
    vim.schedule_wrap(function()
      if api.nvim_buf_is_valid(buf) then
        pcall(refresh, buf)
      end
    end)
  )
  timers[buf] = timer
end

local function write(buf)
  local owner = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local id, row, details = m[1], m[2], m[4]
    if not details.invalid and owner[row] == nil then
      owner[row] = id
    end
  end
  local kept = {}
  local changes = {}
  local current
  for i, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    current = header(line) or current
    local status, text = parse(line, current)
    if status then
      local id = owner[i - 1]
      if id then
        kept[id] = true
        table.insert(
          changes,
          ("UPDATE tasks SET status = %s, description = %s WHERE id = %d;"):format(quote(status), quote(text), id)
        )
      else
        table.insert(
          changes,
          ("INSERT INTO tasks (status, description) VALUES (%s, %s);"):format(quote(status), quote(text))
        )
      end
    end
  end
  local gone = {}
  for _, id in ipairs(loaded[buf] or {}) do
    if not kept[id] then
      table.insert(gone, tostring(id))
    end
  end
  local script = { "BEGIN;" }
  if #gone > 0 then
    table.insert(script, ("DELETE FROM tasks WHERE id IN (%s);"):format(table.concat(gone, ", ")))
  end
  vim.list_extend(script, changes)
  table.insert(script, "COMMIT;")
  local d = dir(buf)
  sql(d, table.concat(script, "\n"))
  show(buf, sql(d, select))
end

local function window(buf)
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_get_buf(win) == buf then
      vim.wo[win][0].conceallevel = 2
      vim.wo[win][0].concealcursor = "nc"
    end
  end
end

api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    vim.bo[ev.buf].buftype = "acwrite"
    vim.bo[ev.buf].swapfile = false
    vim.bo[ev.buf].undofile = false
    show(ev.buf, sql(dir(ev.buf), select))
    vim.bo[ev.buf].filetype = "markdown"
    window(ev.buf)
    start(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWinEnter", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    window(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWriteCmd", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    write(ev.buf)
  end,
})

api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    conceal(ev.buf)
  end,
})

api.nvim_create_autocmd("InsertEnter", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    vim.b[ev.buf].todo_insert = true
    set_editing(ev.buf, true)
  end,
})

api.nvim_create_autocmd("InsertLeave", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    vim.b[ev.buf].todo_insert = false
    set_editing(ev.buf, false)
  end,
})

api.nvim_create_autocmd("BufWipeout", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    stop(ev.buf)
    loaded[ev.buf] = nil
    if vim.b[ev.buf].todo_insert then
      set_editing(ev.buf, false)
    end
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if vim.b[buf].todo_insert then
        set_editing(buf, false)
      end
    end
  end,
})

api.nvim_create_user_command("TodoEdit", function()
  if not api.nvim_buf_get_name(0):match("^todo://") then
    error("todo: not a todo:// buffer", 0)
  end
  vim.cmd.startinsert()
end, { desc = "Start Insert mode in the todo:// buffer" })
