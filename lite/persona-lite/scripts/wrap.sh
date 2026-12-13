#!/bin/bash
# wrap.sh <out.js> <before> <source.js> <after>
#
# Builds a browser script around a source file, byte for byte: <before>, the
# file, <after>. Then checks that the result is one function expression that
# parses, and fails with DOES NOT PARSE if it is not.
set -u
[ "$#" -eq 4 ] || { echo "usage: wrap.sh <out.js> <before> <source.js> <after>" >&2; exit 2; }
[ -f "$3" ] || { echo "no such source file: $3" >&2; exit 1; }
{ printf '%s\n' "$2"; cat "$3"; printf '\n%s\n' "$4"; } >"$1"
node -e 'new Function("return " + require("fs").readFileSync(process.argv[1], "utf8"))' "$1" 2>/dev/null ||
  { echo "DOES NOT PARSE: $1" >&2; exit 1; }
