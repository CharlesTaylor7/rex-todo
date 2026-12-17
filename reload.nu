#!/usr/bin/env nu

def main [] {
  ^rex config reload
  let data = $env.XDG_DATA_HOME? | default ($env.HOME | path join .local share) | path join rex-todo
  for pane in (glob ($data | path join "*" "pane")) {
    let id = open --raw $pane | str trim
    if ($id | is-not-empty) {
      ^rex block close $id | complete | ignore
    }
    rm -f $pane
  }
  for editing in (glob ($data | path join "*" "editing")) {
    rm -f $editing
  }
}
