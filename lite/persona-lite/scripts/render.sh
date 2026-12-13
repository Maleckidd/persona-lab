#!/bin/bash
# render.sh <template> <out> NAME=value | NAME=@file ...
#
# Writes <template> to <out> with every {{NAME}} replaced by its value, or by
# the contents of a file for NAME=@file. One pass, so a value that itself holds
# {{...}} stays as it is. Fails, naming them, if a placeholder is left unfilled.
set -u
[ "$#" -ge 2 ] || { echo "usage: render.sh <template> <out> NAME=value|NAME=@file ..." >&2; exit 2; }
tpl="$1"
out="$2"
shift 2
[ -f "$tpl" ] || { echo "no such template: $tpl" >&2; exit 1; }
names=""
for kv in "$@"; do
  k="${kv%%=*}"
  v="${kv#*=}"
  case "$k" in
    '' | *[!A-Z0-9_]*) echo "bad placeholder name: $k" >&2; exit 2 ;;
  esac
  case "$v" in
    @*)
      f="${v#@}"
      [ -f "$f" ] || { echo "no such file for $k: $f" >&2; exit 1; }
      v="$(cat "$f")"
      ;;
  esac
  export "RENDER_$k=$v"
  names="$names $k"
done
RENDER_NAMES="$names" perl -0pe '
  BEGIN { %ok = map { $_ => 1 } split " ", $ENV{RENDER_NAMES} }
  s/\{\{([A-Z0-9_]+)\}\}/$ok{$1} ? $ENV{"RENDER_$1"} : "{{$1}}"/ge
' "$tpl" >"$out"
# what the template asks for and the call did not give
left="$(RENDER_NAMES="$names" perl -0ne '
  BEGIN { %ok = map { $_ => 1 } split " ", $ENV{RENDER_NAMES} }
  while (/\{\{([A-Z0-9_]+)\}\}/g) { print "$1\n" unless $ok{$1} }
' "$tpl" | sort -u | tr '\n' ' ')"
[ -z "$left" ] || { echo "UNFILLED: $left" >&2; exit 1; }
