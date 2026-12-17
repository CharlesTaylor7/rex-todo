coming out of my cage

## Actions

- Todo: Add Task: asks for a description and adds a task to the current session.
- Todo: Show Tasks: lists the session's tasks. Pick a task, then pick its new status.
- Todo: Edit Tasks: opens the session's todo pane in edit mode.
- Todo: Toggle Pane: opens or closes the session's todo list in a pane on the right of the window. The pane runs `neorex` on a `todo://` buffer.

## Reload

`./reload.nu` reloads the Rex config and closes the todo pane of each session. The next Toggle Pane opens a new pane with the current code.

## todo.nvim

`todo.nvim` is a Neovim plugin for `todo://<session folder>` buffers. Neovim must load it for the todo pane to work.

- `todo://<session folder>` is a read-only view. Tasks are listed under a `## Started`, `## Todo` or `## Done` header. The view shows the tasks again each second.
- `e` in the view, or `:TodoEdit`, opens the edit buffer: the file `<session folder>/todo.md`, filled from SQLite. It has no headers. Each task is one `- [ ]`, `- [/]` or `- [x]` line.
- In the edit buffer, a list item with no box is a `todo` task.
- `:w`, `:wq`, `:x` or `ZZ` in the edit buffer writes the file, saves the changes to SQLite and swaps back to the view. Edits keep the id and created time of each task.
- `:q` or `:TodoView` in the edit buffer swaps back to the view, and opens the view if it is not open. `:q!` or `ZQ` discards the changes.
- In any other buffer, `:TodoView` opens the view of the current Rex session, and `:TodoEdit` opens its edit buffer. Neovim must run in a Rex block (`REX_BLOCK` set).
- `todo.md` keeps the text of the last save. Each load of the file, and each `e`, fills the buffer again from SQLite.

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


