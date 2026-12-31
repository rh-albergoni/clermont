#!/bin/sh
# Creates the tag of the next version and prints its name.
# Last tag + 1 at the end (v0.2.0 -> v0.2.1). A higher FrameworkVersion in the code wins: that is how you move to 0.3.0.
set -eu
FILE=framework/src/clermont.app.pas
CODE=$(sed -n "s/^ *FrameworkVersion = '\([0-9]*\.[0-9]*\.[0-9]*\)';.*/\1/p" "$FILE")
[ -n "$CODE" ] || { echo "FrameworkVersion not found in $FILE" >&2; exit 1; }
LAST=$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -n 1 || true)
HEAD=$(git rev-parse HEAD)

if [ -n "$LAST" ]; then
  # same commit again: the tag points to it, or to the commit that only writes the number
  C=$(git rev-parse "$LAST^{commit}")
  PARENT=$(git rev-parse -q --verify "$C^" || true)
  if [ "$C" = "$HEAD" ] || { [ "$PARENT" = "$HEAD" ] && [ "$(git log -1 --format=%s "$C")" = "Version ${LAST#v}" ]; }; then
    echo "$LAST"; exit 0
  fi
  N=${LAST#v}
  NEXT="${N%.*}.$((${N##*.} + 1))"
  NEXT=$(printf '%s\n%s\n' "$NEXT" "$CODE" | sort -V | tail -n 1)
else
  NEXT=$CODE
fi

if [ "$NEXT" != "$CODE" ]; then
  git checkout -q --detach
  sed -i "s/^\( *FrameworkVersion = '\)[^']*/\1$NEXT/" "$FILE"
  git commit -q -m "Version $NEXT" "$FILE"
fi
git tag -a "v$NEXT" -m "Clermont $NEXT"
echo "v$NEXT"
