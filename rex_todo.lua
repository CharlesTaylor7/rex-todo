local M = {}

local data_home = os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")
local db_dir = data_home .. "/rex-todo"
local db_path = db_dir .. "/todo.db"

local statuses = { "todo", "in progress", "done" }

local function quote(text)
  return "'" .. tostring(text):gsub("'", "''") .. "'"
end

local function table_name(session_id)
  return '"session_' .. session_id:gsub("[^%w]", "_") .. '"'
end

local function sql(script)
  local mkdir = rex.exec({ "mkdir", "-p", db_dir })
  if not mkdir or not mkdir.ok then
    error("rex-todo: cannot create " .. db_dir, 0)
  end
  local r, err = rex.exec({ "sqlite3", "-json", db_path }, { stdin = script, timeout = 10 })
  if not r then
    error("rex-todo: " .. err, 0)
  end
  if not r.ok then
    error("rex-todo: " .. r.stderr, 0)
  end
  if r.stdout:match("^%s*$") then
    return {}
  end
  return rex.json.decode(r.stdout) or {}
end

local function ensure(session_id)
  return "CREATE TABLE IF NOT EXISTS "
    .. table_name(session_id)
    .. " (id INTEGER PRIMARY KEY AUTOINCREMENT,"
    .. " created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),"
    .. " status TEXT NOT NULL DEFAULT 'todo' CHECK (status IN ('todo', 'in progress', 'done')),"
    .. " description TEXT NOT NULL);\n"
end

function M.add(session_id, description)
  sql(ensure(session_id) .. "INSERT INTO " .. table_name(session_id) .. " (description) VALUES (" .. quote(description) .. ");")
end

function M.list(session_id)
  return sql(ensure(session_id) .. "SELECT id, created_at, status, description FROM " .. table_name(session_id) .. " ORDER BY id;")
end

function M.set_status(session_id, id, status)
  sql(ensure(session_id) .. "UPDATE " .. table_name(session_id) .. " SET status = " .. quote(status) .. " WHERE id = " .. tonumber(id) .. ";")
end

rex.action({
  name = "todo_add",
  title = "Todo: Add Task",
  category = "Todo",
  run = function(ctx)
    local text = rex.ui.input({ title = "New task", placeholder = "Description" })
    if text == nil or text:match("^%s*$") then
      return
    end
    M.add(ctx.session_id, text)
  end,
})

rex.action({
  name = "todo_list",
  title = "Todo: Show Tasks",
  category = "Todo",
  run = function(ctx)
    local tasks = M.list(ctx.session_id)
    if #tasks == 0 then
      rex.ui.pick({ title = "No tasks in this session", items = { "OK" } })
      return
    end
    local items = {}
    for _, t in ipairs(tasks) do
      table.insert(items, {
        id = tostring(t.id),
        title = t.description,
        subtitle = t.created_at,
        detail = t.status,
      })
    end
    local picked = rex.ui.pick({ title = "Tasks", items = items, confirm = "Change status" })
    if picked == nil then
      return
    end
    local status = rex.ui.pick({ title = "Status", items = statuses })
    if status == nil then
      return
    end
    M.set_status(ctx.session_id, picked, status)
  end,
})

return M
