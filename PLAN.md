# Rex todo plugin

## Requirements

- A Rex plugin that keeps a todo list for each Rex session.
- Storage is SQLite, with one table for each session.
- Each task has a created time, a status and a description.

## todo:// buffer plan

### Neovim plugin: `~/.config/nvim/after/plugin/todo.lua`

- It handles `todo://<session folder>` with `BufReadCmd` and `BufWriteCmd`, as oil does with `oil://`. Every Neovim loads it, and `:e todo://…` works outside Rex too.
- The buffer is `buftype=acwrite`. Your `<leader>w` then saves it with `:wall` and skips its `mkdir`, which acts only on `buftype=""` (`after/plugin/write.lua:6`, `:18`).
- It reads and writes the database with `sqlite3 -json`, as `rex_todo.lua:42` does. If the `tasks` table is not there, it creates it with the same schema as `rex_todo.lua:55-59`.
- **View mode** (the start mode): the buffer cannot be changed. It checks the database again every second, like `todo-pane:35-50`. It shows `- [ ] text` lines in status order, then by `created_at` (`todo-edit:9`).
- **Edit mode**: `i` makes the buffer editable and puts one extmark with the task id on each line (`invalidate = true`). `:w` writes in one transaction: valid marks update their rows, lines with no mark become new `todo` tasks, and ids with no valid mark are deleted. Then it goes back to view mode. The line parser stays as it is now (`todo-edit:18`), with or without a checkbox.
- While edit mode is on, it keeps the `editing` file in the session folder. `todo_edit` checks that file so it does not send `i` into a buffer you are editing (`rex_todo.lua`, `editing()`).

### Rex layer (`rex-todo` repo)

- `todo-pane` becomes a thin launcher. It sends its own resume command (OSC 7577) and removes `OSC7577_TOKEN` (`todo-pane:5-11`, `:26`). Then it runs `neorex todo://<session folder>`. Without the token, neorex does not register its own resume (`neorex/src/daemon/serve.zig:56`, `resume.zig:3`). This is required because neorex resumes only windows that show files (`neorex/README.md:275`), and a `todo://` buffer is not a file.
- `--edit` tells Neovim to start the buffer in edit mode. The trust rules in `rex_todo.lua:24-29` stay as they are.
- `todo-edit` is removed. `open_pane`, Toggle Pane and the `i` key work as they do now.

