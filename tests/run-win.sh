#!/bin/sh
# Builds the tests for 64-bit Windows, and runs them with Wine on a screen that nobody sees.
# Needs wine, Xvfb, and what scripts/setup-windows.sh build/windows of Arti Studio makes.
# ARTI_WINDOWS names another place for that. See run.sh for ARTI_STUDIO.
# build/win-tests/McpTests.exe also runs on Windows, with MCP_TEST_DIR set to an empty folder.
set -e
cd "$(dirname "$0")/.."
ROOT=$PWD
STUDIO=$(cd "${ARTI_STUDIO:-../arti-studio}" && pwd)
WINDOWS=${ARTI_WINDOWS:-$STUDIO/build/windows}
OUT=$ROOT/build/win-tests
if [ ! -x "$WINDOWS/bin/ppcrossx64" ]; then
  echo "The compiler for Windows is missing. Make it with scripts/setup-windows.sh of Arti Studio." >&2
  exit 2
fi
rm -rf "$OUT/units" "$OUT/wine/drive_c/mcp test"
mkdir -p "$OUT/units"
"$WINDOWS/bin/ppcrossx64" -n -Twin64 "-Fu$WINDOWS/units/rtl" "-Fu$WINDOWS/units/*" "-FD$WINDOWS/bin" \
  -Mdelphi -FaArtiWindowsText -Fcutf8 -FNVcl -gl -Cr -Co -O2 -vew -vm4104,4105 "-Fu$STUDIO/src/vcl" \
  "-Fu$ROOT/src" "-Fu$ROOT/tests" "-FU$OUT/units" "-FE$OUT" "$ROOT/tests/McpTests.dpr"
export OUT
exec xvfb-run -a sh -c '
  run() {
    env -i PATH="$PATH" HOME="$OUT" LANG=C.UTF-8 DISPLAY="$DISPLAY" XAUTHORITY="$XAUTHORITY" \
      WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" WINEPREFIX="$OUT/wine" \
      MCP_TEST_DIR='\''C:\mcp test'\'' wine "$@"
  }
  [ -d "$OUT/wine" ] || run wineboot -i >/dev/null 2>&1
  mkdir -p "$OUT/wine/drive_c/mcp test"
  code=0
  run "$OUT/McpTests.exe" || code=$?
  run wineboot -k >/dev/null 2>&1 || true
  exit $code'
