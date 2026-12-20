#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export LUA_PATH="src/?.lua;test/?.lua;../smartmi-air-circulator-fan/test/support/?.lua;;"
find src test -name '*.lua' -exec luac -p {} +
for file in test/test_*.lua; do lua "$file"; done
