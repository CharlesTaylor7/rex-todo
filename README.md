coming out of my cage

## Actions

- Todo: Add Task: asks for a description and adds a task to the current session.
- Todo: Show Tasks: lists the session's tasks. Pick a task, then pick its new status.
- Todo: Edit Tasks: opens the session's todo pane in edit mode.
- Todo: Toggle Pane: opens or closes the session's todo list in a pane on the right of the window. The pane runs `neorex` on a `todo://` buffer.

## todo.nvim

`todo.nvim` is a Neovim plugin for `todo://<session folder>` buffers. Neovim must load it for the todo pane to work.

- Tasks are listed under a `## Started`, `## Todo` or `## Done` header.
- In Normal mode the `[ ]` boxes are concealed. In Insert mode the box on the cursor line shows, so you can change the status.
- A list item with no box gets the status of the header above it.
- When the buffer has no changes, it shows the tasks again each second.
- `:w`: saves the changes. Edits keep the id and created time of each task.
- `:TodoEdit`: starts Insert mode.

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


