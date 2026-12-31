#!/bin/sh
# Compiles a program against the framework.
# Usage: MORMOT=/path/to/mORMot2 framework/compile.sh program.pas [debug]
# OUT changes the output folder; EXTRA adds fpc options (e.g. a project's -Fu)
set -e
ROOT="$(cd "$(dirname "$0")" && pwd)"; M="${MORMOT:?define MORMOT}/src"
MODE=release; OPT="-O3"
[ "$2" = debug ] && MODE=debug && OPT="-gh -gl -dFW_DEBUG"
OUT="${OUT:-build}/$MODE"; mkdir -p "$OUT"
fpc -l- -v0e $OPT $FPC_EXTRA $EXTRA -Fu"$ROOT/src" -Fu"$M/core" -Fu"$M/net" -Fu"$M/lib" -Fu"$M/crypt" \
  -Fi"$M" -Fi"$M/core" -Fi"$M/net" -FU"$OUT" -FE"$OUT" "$1"
