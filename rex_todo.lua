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

rex.set("resume.trust.rex_todo", {
  command = { plugin_dir .. "/todo-pane.nu", rex.match.under(data_dir) },
})
rex.set("resume.trust.rex_todo_edit", {
  command = { plugin_dir .. "/todo-pane.nu", rex.match.under(data_dir), "--edit" },
})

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
  return sql(session_id, ensure .. "SELECT id, created_at, status, description FROM tasks ORDER BY CASE status WHEN 'started' THEN 0 WHEN 'todo' THEN 1 ELSE 2 END, created_at, id;")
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

local function pane_file(session_id)
  return session_dir(session_id) .. "/pane"
end

local function saved_pane(session_id)
  local f = io.open(pane_file(session_id), "r")
  if not f then
    return nil
  end
  local id = f:read("*l")
  f:close()
  if not id or id == "" then
    return nil
  end
  local list, err = rex.session.list_blocks({})
  if not list then
    error(err, 0)
  end
  for _, b in ipairs(list.blocks or {}) do
    if b.block_id == id then
      return b
    end
  end
end

local function save_pane(session_id, block_id)
  local f, err = io.open(pane_file(session_id), "w")
  if not f then
    error("rex-todo: " .. err, 0)
  end
  f:write(block_id, "\n")
  f:close()
end

local function editing(session_id)
  local f = io.open(session_dir(session_id) .. "/editing", "r")
  if f then
    f:close()
    return true
  end
  return false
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

local function context_window(ctx)
  local view, err = rex.session.view({})
  if not view then
    error(err, 0)
  end
  local window = current_window(ctx, view)
  if not window then
    error("rex-todo: no window", 0)
  end
  return window
end

local function open_pane(ctx, window, edit)
  sql(ctx.session_id, ensure)
  local command = { plugin_dir .. "/todo-pane.nu", session_dir(ctx.session_id) }
  if edit then
    table.insert(command, "--edit")
  end
  local neighbor = rightmost_block(tiled_layout(window))
  local created, serr = rex.session.new_split({
    anchor_id = tiled_root(window),
    direction = "horizontal",
    side = "after",
    focus = edit,
    layout = {
      block = {
        flavor = "com.superlogical.terminal.shell",
        label = pane_label,
        options = { command = command },
      },
    },
  })
  if serr then
    error(serr, 0)
  end
  save_pane(ctx.session_id, created.block_ids[1])
  rex.session.resize_pane({
    before_block_id = neighbor,
    after_block_id = created.block_ids[1],
    direction = "horizontal",
    ratio = 0.75,
  })
end

local function show_pane(window, pane)
  if pane.placement == "placed" and pane.window_id == window.window_id then
    return
  end
  local _, err = rex.session.move_block({
    block_id = pane.block_id,
    anchor_block_id = rightmost_block(tiled_layout(window)),
    direction = "horizontal",
    side = "after",
    ratio = 0.75,
  })
  if err then
    error(err, 0)
  end
end

rex.action({
  name = "todo_pane_toggle",
  title = "Todo: Toggle Pane",
  category = "Todo",
  run = function(ctx)
    local window = context_window(ctx)
    local pane = saved_pane(ctx.session_id)
    if not pane then
      open_pane(ctx, window, false)
      return
    end
    if pane.placement == "placed" and pane.window_id == window.window_id then
      local _, err = rex.session.detach_block({ block_id = pane.block_id })
      if err then
        error(err, 0)
      end
      return
    end
    show_pane(window, pane)
  end,
})

rex.action({
  name = "todo_edit",
  title = "Todo: Edit Tasks",
  category = "Todo",
  run = function(ctx)
    local window = context_window(ctx)
    local pane = saved_pane(ctx.session_id)
    if not pane then
      open_pane(ctx, window, true)
      return
    end
    show_pane(window, pane)
    rex.session.focus_block({ block_id = pane.block_id })
    if editing(ctx.session_id) then
      return
    end
    local _, werr = rex.call("block.method", {
      session_id = ctx.session_id,
      block_id = pane.block_id,
      method = "write",
      args = { data = "e" },
    })
    if werr then
      error(werr, 0)
    end
  end,
})

return M
