#!/bin/sh
# Builds the Svelte bundle, copies it into the Swift package and runs the app.
#   ./run.sh                    open the window
#   ./run.sh --self-test <dir>  click through the demo, write snapshots + view tree, quit
#   ./run.sh --styled [--self-test <dir>]  the same for the styled demo (js/src/styled, Skeleton classes)
set -e
cd "$(dirname "$0")"
if [ "$1" = "--styled" ]; then
	shift
	(cd js && pnpm install --silent && pnpm build:styled)
	swift build -q
	export SVELTE_APPKIT_JS="$PWD/js/dist-styled/app.js"
	exec "$(swift build --show-bin-path)/SvelteAppKitDemo" "$@"
fi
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
