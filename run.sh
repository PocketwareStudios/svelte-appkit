#!/bin/sh
# Builds the Svelte bundle, copies it into the Swift package and runs the app.
#   ./run.sh                    open the window
#   ./run.sh --self-test <dir>  click through the demo, write snapshots + view tree, quit
set -e
cd "$(dirname "$0")"
(cd js && pnpm install --silent && pnpm build >/dev/null)
mkdir -p Sources/SvelteAppKitDemo/Resources
cp js/dist/app.js Sources/SvelteAppKitDemo/Resources/app.js
swift build -q
BIN="$(swift build --show-bin-path)/SvelteAppKitDemo"
if [ "$1" = "--self-test" ]; then
	# The network step talks to tools/test-server.mjs.
	PORT="${SELFTEST_PORT:-8787}"
	node tools/test-server.mjs "$PORT" >/dev/null &
	SERVER=$!
	trap 'kill $SERVER 2>/dev/null' EXIT
	sleep 0.5
	SELFTEST_SERVER="http://127.0.0.1:$PORT" "$BIN" "$@"
else
	exec "$BIN" "$@"
fi
