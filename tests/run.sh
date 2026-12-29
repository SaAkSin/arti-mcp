#!/bin/sh
# Builds and runs the tests. They need no screen.
# Set ARTI_STUDIO to the sources of Arti Studio if they are not next to this folder, FPC to
# the compiler, and FPCFLAGS to extra options for it.
set -e
cd "$(dirname "$0")/.."
ROOT=$PWD
STUDIO=${ARTI_STUDIO:-../arti-studio}
if [ ! -f "$STUDIO/scripts/fpc.sh" ]; then
  echo "Set ARTI_STUDIO to the sources of Arti Studio." >&2
  exit 2
fi
cd "$STUDIO"
. scripts/fpc.sh
OUT=$ROOT/build/tests
rm -rf "$OUT"
mkdir -p "$OUT/units"
compile -dVCL_HEADLESS -gl -Cr -Co "-Fu$ROOT/src" "-Fu$ROOT/tests" "-FU$OUT/units" "-FE$OUT" \
  "$ROOT/tests/McpTests.dpr"
# A socket has only a short name.
MCP_TEST_DIR=$(mktemp -d)
export MCP_TEST_DIR
trap 'rm -rf "$MCP_TEST_DIR"' EXIT
"$OUT/McpTests"

# In a web app with Paravel, which is a part of Arti Studio
mkdir -p "$OUT/paravel"
compile -gl -Cr -Co "-Fu$ROOT/src" "-FU$OUT/paravel" "-FE$OUT" "$ROOT/tests/ParavelTests.dpr"
# The settings and the log
mkdir -p "$MCP_TEST_DIR/site"
(cd "$MCP_TEST_DIR/site" && PARAVEL_BASE_PATH=$PWD "$OUT/ParavelTests")

# The example. AI programs and the app share its tools.
mkdir -p "$OUT/example"
compile -dVCL_HEADLESS "-Fu$ROOT/src" "-FU$OUT/units" "-FE$OUT/example" "$ROOT/examples/OrderDesk/OrderDesk.dpr"
compile "-Fu$ROOT/src" "-FU$OUT/paravel" "-FE$OUT/example" "$ROOT/examples/OrderDesk/OrderWeb.dpr"
answer() {
  grep -q "$1" "$MCP_TEST_DIR/answers" && return
  echo "The example has not answered $1:" >&2
  cat "$MCP_TEST_DIR/answers" >&2
  exit 1
}
{
  echo '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"add_order","arguments":{"customer":"Kim"}}}'
  echo '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_orders"}}'
} > "$MCP_TEST_DIR/questions"
(cd "$MCP_TEST_DIR/site" && PARAVEL_BASE_PATH=$PWD "$OUT/example/OrderWeb" mcp:start orders) \
  < "$MCP_TEST_DIR/questions" > "$MCP_TEST_DIR/answers"
answer '1. Kim'
HOME=$MCP_TEST_DIR XDG_CONFIG_HOME=$MCP_TEST_DIR "$OUT/example/OrderDesk" --mcp \
  < "$MCP_TEST_DIR/questions" > "$MCP_TEST_DIR/answers"
answer 'has not allowed'
# The unit for the palette of the IDE
compile "-Fu$ROOT/src" "-FU$OUT/units" -dVCL_HEADLESS "$ROOT/design/McpReg.pas"
echo "The example works"
