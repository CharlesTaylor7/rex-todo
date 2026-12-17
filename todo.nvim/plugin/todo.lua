local api = vim.api
local ns = api.nvim_create_namespace("todo")
local group = api.nvim_create_augroup("todo", { clear = true })

local marks = { todo = " ", started = "/", done = "x" }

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
  for i, t in ipairs(tasks) do
    lines[i] = ("- [%s] %s"):format(marks[t.status], (t.description:gsub("\n", " ")))
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines
end

local function parse(line)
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
  return "todo", text
end

local function replace(buf, lines)
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].modifiable = true
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
end

local function set_editing(buf, on)
  vim.b[buf].todo_editing = on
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

local function stop(buf)
  local timer = timers[buf]
  if timer then
    timer:stop()
    timer:close()
    timers[buf] = nil
  end
end

local function refresh(buf)
  local lines = render(sql(dir(buf), select))
  if not vim.deep_equal(lines, api.nvim_buf_get_lines(buf, 0, -1, false)) then
    replace(buf, lines)
    vim.bo[buf].modifiable = false
  end
end

local edit

local function view(buf)
  stop(buf)
  loaded[buf] = nil
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  set_editing(buf, false)
  replace(buf, render(sql(dir(buf), select)))
  vim.bo[buf].modifiable = false
  vim.keymap.set("n", "i", function()
    edit(buf)
  end, { buffer = buf, desc = "Edit tasks" })
  local timer = assert(vim.uv.new_timer())
  timer:start(
    1000,
    1000,
    vim.schedule_wrap(function()
      if api.nvim_buf_is_valid(buf) and not vim.b[buf].todo_editing then
        pcall(refresh, buf)
      end
    end)
  )
  timers[buf] = timer
end

edit = function(buf)
  stop(buf)
  local tasks = sql(dir(buf), select)
  replace(buf, render(tasks))
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local ids = {}
  for i, t in ipairs(tasks) do
    api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { id = t.id, invalidate = true })
    ids[i] = t.id
  end
  loaded[buf] = ids
  pcall(vim.keymap.del, "n", "i", { buffer = buf })
  set_editing(buf, true)
  vim.bo[buf].modifiable = true
end

local function write(buf)
  if not vim.b[buf].todo_editing then
    vim.bo[buf].modified = false
    return
  end
  local owner = {}
  for _, m in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local id, row, details = m[1], m[2], m[4]
    if not details.invalid and owner[row] == nil then
      owner[row] = id
    end
  end
  local kept = {}
  local changes = {}
  for i, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local status, text = parse(line)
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
  sql(dir(buf), table.concat(script, "\n"))
  view(buf)
end

api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    vim.bo[ev.buf].buftype = "acwrite"
    vim.bo[ev.buf].swapfile = false
    vim.bo[ev.buf].undofile = false
    view(ev.buf)
    vim.bo[ev.buf].filetype = "markdown"
  end,
})

api.nvim_create_autocmd("BufWriteCmd", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    write(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWipeout", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    stop(ev.buf)
    loaded[ev.buf] = nil
    if vim.b[ev.buf].todo_editing then
      set_editing(ev.buf, false)
    end
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if vim.b[buf].todo_editing then
        set_editing(buf, false)
      end
    end
  end,
})

api.nvim_create_user_command("TodoEdit", function()
  local buf = api.nvim_get_current_buf()
  if not api.nvim_buf_get_name(buf):match("^todo://") then
    error("todo: not a todo:// buffer", 0)
  end
  edit(buf)
end, { desc = "Edit the tasks of the todo:// buffer" })
