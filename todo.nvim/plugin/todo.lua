local api = vim.api
local ns = api.nvim_create_namespace("todo")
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

local edit_pattern = "*/rex-todo/*/todo.md"

local function dir(buf)
  local name = api.nvim_buf_get_name(buf)
  if name:match("^todo://") then
    return vim.fs.normalize((name:gsub("^todo://", "")))
  end
  return vim.fs.dirname(name)
end

local function is_edit(buf)
  return api.nvim_buf_get_name(buf):match("/rex%-todo/[^/]+/todo%.md$") ~= nil
end

local function open(name)
  api.nvim_cmd({ cmd = "edit", args = { name }, magic = { file = false, bar = false } }, {})
end

local function find(name)
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_get_name(buf) == name then
      return buf
    end
  end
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

local function render_view(tasks)
  local lines = {}
  local status
  for _, t in ipairs(tasks) do
    if t.status ~= status then
      if #lines > 0 then
        table.insert(lines, "")
      end
      table.insert(lines, "## " .. headers[t.status])
      status = t.status
    end
    table.insert(lines, "- " .. t.description:gsub("\n", " "))
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines
end

local function render_edit(tasks)
  local lines = {}
  local rows = {}
  for i, t in ipairs(tasks) do
    lines[i] = ("- [%s] %s"):format(marks[t.status], (t.description:gsub("\n", " ")))
    rows[i - 1] = t.id
  end
  if #lines == 0 then
    lines[1] = ""
  end
  return lines, rows
end

local function parse(line)
  local rest = line:match("^%s*[-*]%s*(.*)$")
  if not rest then
    return nil
  end
  local mark, text = rest:match("^%[%s*([xX/]?)%s*%]%s*(.*)$")
  if not mark then
    text = rest
  end
  text = vim.trim(text)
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

local function set_editing(d, on)
  local file = d .. "/editing"
  if on then
    local f = io.open(file, "w")
    if f then
      f:close()
    end
  else
    os.remove(file)
  end
end

local function replace(buf, lines)
  local undolevels = vim.bo[buf].undolevels
  vim.bo[buf].modifiable = true
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = undolevels
  vim.bo[buf].modified = false
end

local function fill_view(buf)
  local lines = render_view(sql(dir(buf), select))
  if not vim.deep_equal(lines, api.nvim_buf_get_lines(buf, 0, -1, false)) then
    replace(buf, lines)
  end
  vim.bo[buf].modifiable = false
end

local function fill_edit(buf)
  local lines, rows = render_edit(sql(dir(buf), select))
  replace(buf, lines)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local ids = {}
  for row, id in pairs(rows) do
    api.nvim_buf_set_extmark(buf, ns, row, 0, { id = id, invalidate = true })
    table.insert(ids, id)
  end
  loaded[buf] = ids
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
      if api.nvim_buf_is_valid(buf) and api.nvim_buf_is_loaded(buf) then
        pcall(fill_view, buf)
      end
    end)
  )
  timers[buf] = timer
end

local function abbrev(buf, from, to)
  vim.keymap.set("ca", from, function()
    if vim.fn.getcmdtype() == ":" and vim.fn.getcmdline() == from then
      return to
    end
    return from
  end, { buffer = buf, expr = true })
end

local function setup_edit(buf)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].undofile = false
  fill_edit(buf)
  abbrev(buf, "wq", "w")
  abbrev(buf, "x", "w")
  abbrev(buf, "q", "TodoView")
  vim.keymap.set("n", "ZZ", "<Cmd>write<CR>", { buffer = buf, desc = "Save tasks and show the view" })
  vim.keymap.set("n", "ZQ", "<Cmd>TodoView!<CR>", { buffer = buf, desc = "Discard changes and show the view" })
end

local function edit(view)
  local path = dir(view) .. "/todo.md"
  local buf = find(path)
  if buf and api.nvim_buf_is_loaded(buf) then
    fill_edit(buf)
    api.nvim_win_set_buf(0, buf)
  else
    open(path)
  end
end

local function write(buf)
  if loaded[buf] == nil then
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
  local d = dir(buf)
  local ok, err = pcall(sql, d, table.concat(script, "\n"))
  if not ok then
    vim.bo[buf].modified = true
    vim.notify(tostring(err), vim.log.levels.ERROR)
    return
  end
  local win = api.nvim_get_current_win()
  vim.schedule(function()
    local view = find("todo://" .. d)
    if view and api.nvim_buf_is_loaded(view) then
      fill_view(view)
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
        api.nvim_win_set_buf(win, view)
      end
    elseif api.nvim_buf_is_valid(buf) then
      fill_edit(buf)
    end
  end)
end

api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    vim.bo[ev.buf].buftype = "nofile"
    vim.bo[ev.buf].bufhidden = "hide"
    vim.bo[ev.buf].swapfile = false
    vim.bo[ev.buf].undofile = false
    fill_view(ev.buf)
    vim.bo[ev.buf].filetype = "markdown"
    vim.keymap.set("n", "e", function()
      edit(ev.buf)
    end, { buffer = ev.buf, desc = "Edit tasks" })
    start(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWinEnter", {
  group = group,
  pattern = "todo://*",
  callback = function()
    local wo = vim.wo[0][0]
    wo.fillchars = "eob: "
    wo.number = false
    wo.relativenumber = false
    wo.signcolumn = "no"
    wo.foldcolumn = "0"
    wo.statuscolumn = ""
  end,
})

api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
  group = group,
  pattern = edit_pattern,
  callback = function(ev)
    setup_edit(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWritePost", {
  group = group,
  pattern = edit_pattern,
  callback = function(ev)
    write(ev.buf)
  end,
})

api.nvim_create_autocmd("BufWinEnter", {
  group = group,
  pattern = edit_pattern,
  callback = function(ev)
    set_editing(dir(ev.buf), true)
  end,
})

api.nvim_create_autocmd("BufWinLeave", {
  group = group,
  pattern = edit_pattern,
  callback = function(ev)
    set_editing(dir(ev.buf), false)
  end,
})

api.nvim_create_autocmd("BufUnload", {
  group = group,
  pattern = edit_pattern,
  callback = function(ev)
    loaded[ev.buf] = nil
    set_editing(dir(ev.buf), false)
  end,
})

api.nvim_create_autocmd("BufWipeout", {
  group = group,
  pattern = "todo://*",
  callback = function(ev)
    stop(ev.buf)
  end,
})

api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if is_edit(buf) then
        set_editing(dir(buf), false)
      end
    end
  end,
})

local function session_dir()
  if not os.getenv("REX_BLOCK") then
    return nil, "todo: not in a Rex session"
  end
  local started, proc = pcall(vim.system, { "rex", "whoami", "--json" }, { text = true })
  if not started then
    return nil, "todo: cannot run rex"
  end
  local r = proc:wait(10000)
  if r.code ~= 0 then
    return nil, "todo: " .. vim.trim(r.stderr or "")
  end
  local ok, who = pcall(vim.json.decode, r.stdout)
  if not ok or type(who) ~= "table" or type(who.session_id) ~= "string" then
    return nil, "todo: rex whoami gave no session"
  end
  local data = os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")
  return data .. "/rex-todo/" .. who.session_id:gsub("[^%w%-]", "_")
end

local function open_view(name)
  local view = find(name)
  if view and api.nvim_buf_is_loaded(view) then
    fill_view(view)
    api.nvim_win_set_buf(0, view)
  else
    open(name)
  end
end

local function open_session_view()
  local d, err = session_dir()
  if not d then
    vim.notify(err, vim.log.levels.ERROR)
    return false
  end
  open_view("todo://" .. d)
  return true
end

api.nvim_create_user_command("TodoEdit", function()
  if is_edit(0) then
    return
  end
  if not api.nvim_buf_get_name(0):match("^todo://") and not open_session_view() then
    return
  end
  edit(api.nvim_get_current_buf())
end, { desc = "Edit the tasks of the todo:// buffer, or of the current Rex session" })

api.nvim_create_user_command("TodoView", function(opts)
  local buf = api.nvim_get_current_buf()
  local name = api.nvim_buf_get_name(buf)
  if name:match("^todo://") then
    fill_view(buf)
    return
  end
  if not is_edit(buf) then
    open_session_view()
    return
  end
  if vim.bo[buf].modified and not opts.bang then
    vim.notify("E37: No write since last change (add ! to override)", vim.log.levels.ERROR)
    return
  end
  open_view("todo://" .. dir(buf))
end, { bang = true, desc = "Show the todo:// view of the edit buffer, or of the current Rex session" })
