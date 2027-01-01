#!/usr/bin/env bash
# Builds the website with the app in it, into site/dist: the pages at / and the
# app in the browser at /app/.
#
#     tool/build_web.sh                           # with the map server it is served from
#     tool/build_web.sh https://maps.example.org  # with another one
#
# The map server in server/ serves the result when it finds it (SITE_DIR in
# main.go). Anything else has to do what its site.go and relay.go do:
#   - send the headers in site/dist/_headers, or the app has no second thread to
#     draw on, and is slower;
#   - pass on /app/fonts/, or names in other alphabets are rows of boxes.
set -euo pipefail
cd "$(dirname "$0")/.."
server=${1:-/}
flutter=$(command -v "${FLUTTER:-flutter}")

(cd site && npm run build)

# WebAssembly, and JavaScript for browsers that can't run it. Nothing comes from
# Google's servers, which is what Flutter does when it isn't told otherwise.
# (Git Bash on Windows would make a folder on the disk of "/app/".)
MSYS2_ARG_CONV_EXCL='--' "$flutter" build web --release --wasm --base-href=/app/ --no-web-resources-cdn \
  --dart-define=HOLDFAST_SERVER="$server"

# The letters Flutter always asks for, from where web/flutter_bootstrap.js says.
letters=$(dirname "$flutter")/cache/artifacts/material_fonts/roboto-regular.ttf
grep -oE 'roboto/v[0-9]+/[A-Za-z0-9_-]+\.(ttf|woff2)' build/web/main.dart.js | sort -u | while read -r name; do
  mkdir -p "build/web/fonts/$(dirname "$name")"
  cp "$letters" "build/web/fonts/$name"
done

# Only for finding faults in Flutter itself, and a third of the whole.
find build/web -name '*.symbols' -delete
rm -rf site/dist/app
cp -r build/web site/dist/app
cat > site/dist/_headers <<'H'
/app/*
  Cross-Origin-Opener-Policy: same-origin
  Cross-Origin-Embedder-Policy: require-corp
H
du -sh site/dist/app
