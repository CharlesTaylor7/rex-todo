local M = {}

local data_home = os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")
local data_dir = data_home .. "/rex-todo"

local statuses = { "todo", "started", "done" }

local function quote(text)
  return "'" .. tostring(text):gsub("'", "''") .. "'"
end

local plugin_dir
for template in package.path:gmatch("[^;]+") do
  local path = template:gsub("%?", "rex_todo")
  local f = io.open(path, "r")
  if f then
    f:close()
    plugin_dir = path:match("^(.*)/[^/]*$")
    break
  end
end
local pane_label = "todo"

local function session_dir(session_id)
  return data_dir .. "/" .. session_id:gsub("[^%w%-]", "_")
end

local function sql(session_id, script)
  local dir = session_dir(session_id)
  local mkdir = rex.exec({ "mkdir", "-p", dir })
  if not mkdir or not mkdir.ok then
    error("rex-todo: cannot create " .. dir, 0)
  end
  local r, err = rex.exec({ "sqlite3", "-json", dir .. "/todo.db" }, { stdin = script, timeout = 10 })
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

local ensure = "CREATE TABLE IF NOT EXISTS tasks"
  .. " (id INTEGER PRIMARY KEY AUTOINCREMENT,"
  .. " created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),"
  .. " status TEXT NOT NULL DEFAULT 'todo' CHECK (status IN ('todo', 'started', 'done')),"
  .. " description TEXT NOT NULL);\n"

function M.add(session_id, description)
  sql(session_id, ensure .. "INSERT INTO tasks (description) VALUES (" .. quote(description) .. ");")
end

function M.list(session_id)
  return sql(session_id, ensure .. "SELECT id, created_at, status, description FROM tasks ORDER BY id;")
end

function M.set_status(session_id, id, status)
  sql(session_id, ensure .. "UPDATE tasks SET status = " .. quote(status) .. " WHERE id = " .. tonumber(id) .. ";")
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

rex.action({
  name = "todo_edit",
  title = "Todo: Edit Tasks",
  category = "Todo",
  run = function(ctx)
    sql(ctx.session_id, ensure)
    local w, err = rex.session.new_window({
      window_label = "Todo",
      layout = rex.layout.block({
        flavor = "com.superlogical.terminal.shell",
        options = {
          command = { plugin_dir .. "/todo-edit", session_dir(ctx.session_id) },
        },
      }),
    })
    if not w then
      error(err, 0)
    end
    rex.session.focus_block({ block_id = w.block_ids[1] })
    if ctx.client_id then
      local _, perr = rex.call("client.perform", {
        client_id = ctx.client_id,
        action = "session.select",
        args = { session_id = ctx.session_id, window_id = w.window_id },
      })
      if perr then
        error(perr, 0)
      end
    end
  end,
})

local function current_window(ctx, view)
  local window_id = view.active_window_id
  if ctx.block_id then
    local b = rex.session.describe_block({ block_id = ctx.block_id })
    if b and b.block and b.block.window_id then
      window_id = b.block.window_id
    end
  end
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == window_id then
      return w
    end
  end
end

local function find_pane(window)
  for _, layer in ipairs(window.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      if b.label == pane_label then
        return b.block_id
      end
    end
  end
end

local function rightmost_block(node)
  if node.block_id then
    return node.block_id
  end
  if node.split.direction == "horizontal" then
    return rightmost_block(node.split.after)
  end
  return rightmost_block(node.split.before)
end

local function tiled_layout(window)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind == "tiled" and layer.layout then
      return layer.layout
    end
  end
end

local function tiled_root(window)
  for _, layer in ipairs(window.layers or {}) do
    if layer.kind == "tiled" and layer.layout then
      if layer.layout.split then
        return layer.layout.split.split_id
      end
      return layer.layout.block_id
    end
  end
end

rex.action({
  name = "todo_pane_toggle",
  title = "Todo: Toggle Pane",
  category = "Todo",
  run = function(ctx)
    local view, err = rex.session.view({})
    if not view then
      error(err, 0)
    end
    local window = current_window(ctx, view)
    if not window then
      error("rex-todo: no window", 0)
    end
    local existing = find_pane(window)
    if existing then
      local _, cerr = rex.call("block.close", { session_id = ctx.session_id, block_id = existing })
      if cerr then
        error(cerr, 0)
      end
      return
    end
    local neighbor = rightmost_block(tiled_layout(window))
    local created, serr = rex.session.new_split({
      anchor_id = tiled_root(window),
      direction = "horizontal",
      side = "after",
      ratio = 0.75,
      focus = false,
      layout = {
        block = {
          flavor = "com.superlogical.terminal.shell",
          label = pane_label,
          options = {
            command = { plugin_dir .. "/todo-pane", session_dir(ctx.session_id) },
          },
        },
      },
    })
    if serr then
      error(serr, 0)
    end
    rex.session.resize_pane({
      before_block_id = neighbor,
      after_block_id = created.block_ids[1],
      direction = "horizontal",
      ratio = 0.75,
    })
  end,
})

return M
