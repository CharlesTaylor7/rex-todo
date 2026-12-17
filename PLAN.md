# Rex todo plugin

## Requirements

- A Rex plugin that keeps a todo list for each Rex session.
- Storage is SQLite, with one table for each session.
- Each task has a created time, a status and a description.

## Other requirements

- A todo pane that shows the current session's list.
- Rex actions and key bindings to add a task, change its status and delete it.
- A command line interface, so agents in the session can read and update the list.
- Status values: todo, in progress, done.
- A completed time on each task.
- Edit a task's description.
- Reorder tasks.
- The table lifecycle follows the session: create it on `session_created`, and keep or drop it on `session_destroyed`.
- One database file at a fixed location, shared by all sessions.
