#!/bin/sh
# Compiles the clermont tool if it is missing or out of date, and runs it. Called by the project's ./clermont.
set -e
CLERMONT_HOME="$(cd "$CLERMONT_HOME" && pwd)"; export CLERMONT_HOME
OUT="${CLERMONT_BUILD:-$CLERMONT_HOME/build/clermont}"; BIN="$OUT/clermont"
if [ ! -x "$BIN" ] || [ -n "$(find "$CLERMONT_HOME/cli" "$CLERMONT_HOME/src" \( -name '*.pas' -o -name '*.inc' \) -newer "$BIN" 2>/dev/null | head -n 1)" ]; then
  if command -v fpc >/dev/null 2>&1; then
    : "${MORMOT:?set MORMOT or create the vendor/mormot2 symlink}"
    mkdir -p "$OUT/units.$$"
    trap 'find "$OUT/units.$$" -type f -delete 2>/dev/null; rmdir "$OUT/units.$$" 2>/dev/null || true' EXIT
    # compiles on the side and swaps in one step: two clermont runs at the same time do not get in each other's way
    if ! fpc -l- -v0e -O2 $FPC_EXTRA "-Fu$CLERMONT_HOME/src/*" "-Fi$CLERMONT_HOME/src/*" -Fu"$CLERMONT_HOME/cli" -Fu"$MORMOT/src/core" -Fi"$MORMOT/src" -Fi"$MORMOT/src/core" \
      -FU"$OUT/units.$$" -o"$OUT/units.$$/clermont" "$CLERMONT_HOME/cli/tool.pas" >"$OUT/units.$$/log" 2>&1; then
      grep -E 'Error|Fatal' "$OUT/units.$$/log" >&2; echo "The clermont tool did not compile." >&2; exit 1
    fi
    mv "$OUT/units.$$/clermont" "$BIN"; touch "$BIN"
    find "$OUT/units.$$" -type f -delete; rmdir "$OUT/units.$$"; trap - EXIT
  elif [ ! -x "$BIN" ]; then
    echo "Free Pascal (fpc) not found. With Docker, run it inside the container: docker compose exec app bash" >&2; exit 1
  fi
fi
exec "$BIN" "$@"
