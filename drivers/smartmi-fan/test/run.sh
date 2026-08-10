#!/usr/bin/env sh
# Local offline test runner for the Smartmi fan driver's pure-Lua modules.
# Requires: lua 5.4+ (uses the test-only bit32 shim under test/support).
# The SmartThings Edge runtime (Lua 5.3) provides bit32 natively, so the shim
# is on LUA_PATH here only, never packaged with the driver.
set -e
cd "$(dirname "$0")/.."   # driver root (drivers/smartmi-fan)

# require "lockbox"           -> src/lockbox/init.lua   (via src/?/init.lua)
# require "lockbox.cipher..." -> src/lockbox/cipher/... (via src/?.lua)
# require "tuya.crypto"       -> src/tuya/crypto.lua
# require "dp_map"            -> src/dp_map.lua
# require "bit32"             -> test/support/bit32.lua  (test only)
export LUA_PATH="src/?.lua;src/?/init.lua;test/support/?.lua;test/golden/?.lua;;"

fail=0
for t in test/test_*.lua; do
  if lua "$t"; then :; else fail=1; fi
done

if [ "$fail" -eq 0 ]; then
  echo "ALL TESTS PASSED"
else
  echo "SOME TESTS FAILED"
fi
exit $fail
