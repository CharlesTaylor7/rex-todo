#!/usr/bin/env nu

def report [token: any, args: list<string>] {
  if $token == null { return }
  let argv = [($env.FILE_PWD | path join todo-pane.nu)] | append $args
  let body = $"pid=($nu.pid):time=(date now | format date '%s'):argv=($argv | each {|a| $a | encode base64 } | str join ',')"
  let mac = $"($body):($token)" | hash sha256
  print -n $"\e]7577;($body):mac=($mac)\e\\"
}

def main [dir: path, --edit] {
  let token = $env.OSC7577_TOKEN?
  hide-env -i OSC7577_TOKEN
  report $token [$dir]
  let args = if $edit { [-c TodoEdit] } else { [] }
  exec neorex $"todo://($dir)" ...$args
}
