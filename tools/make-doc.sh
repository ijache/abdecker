#!/bin/sh
# Builds the API documentation of the unit abdecker (source/abdecker.pas)
# with PasDoc into docs/api/ (HTML). Run it after changing the interface of
# abdecker.pas and commit docs/api/ with the change.
#
# PasDoc: https://pasdoc.github.io, releases at
# https://github.com/pasdoc/pasdoc/releases. Unpack a release to
# tools/pasdoc/ (not in the repository), put pasdoc into the PATH, or name it:
#   PASDOC=<path> sh tools/make-doc.sh
set -e
cd "$(dirname "$0")/.."

if [ -z "$PASDOC" ]; then
  for p in tools/pasdoc/bin/pasdoc.exe tools/pasdoc/bin/pasdoc; do
    [ -x "$p" ] && PASDOC=$p && break
  done
fi
PASDOC=${PASDOC:-pasdoc}

# the title without the version: a new version then changes only abdecker.html
# (the constant AbdeckerVersion), not every page
OUT=docs/api

# empty the folder (not remove it: an open folder cannot be removed on Windows)
mkdir -p "$OUT"
rm -rf "$OUT"/*
"$PASDOC" --format html --output "$OUT" --title "abdecker" \
  --exclude-generator --verbosity 1 source/abdecker.pas
echo "API documentation in $OUT/index.html"
