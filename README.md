coming out of my cage

## Actions

- Todo: Add Task: asks for a description and adds a task to the current session.
- Todo: Show Tasks: lists the session's tasks. Pick a task, then pick its new status.
- Todo: Edit Tasks: opens the session's todo pane in edit mode.
- Todo: Toggle Pane: opens or closes the session's todo list in a pane on the right of the window. The pane runs `neorex` on a `todo://` buffer.

## todo.nvim

`todo.nvim` is a Neovim plugin for `todo://<session folder>` buffers. Neovim must load it for the todo pane to work.

- View mode: the buffer is read-only and shows the tasks again each second.
- `i`: starts edit mode.
- `:w`: saves the changes and goes back to view mode. Edits keep the id and created time of each task.
- `:TodoEdit`: starts edit mode.

### Install

Link the plugin folder into a start package. Neovim loads every `pack/*/start/*` folder in `'packpath'` at startup.

```sh
mkdir -p ~/.config/nvim/pack/local/start
ln -s ~/tools/rex-todo/todo.nvim ~/.config/nvim/pack/local/start/todo.nvim
```

Do not install it with `vim.pack`. `vim.pack` uses `git clone`, and `todo.nvim` is not the root of a repository.

## Statuses

- `todo` `[ ]`: not started. New tasks start here.
- `started` `[/]`: being worked on.
- `done` `[x]`: finished.


