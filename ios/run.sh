#!/bin/sh
# Builds the Svelte bundle and the iOS app, then runs it in the simulator.
#   ios/run.sh                    open it in the Simulator
#   ios/run.sh --self-test <dir>  click through the demo, write PNGs + the view tree to <dir>, exit 0/1
#   ios/run.sh --styled [--self-test <dir>]  the same for the styled demo (js/src/styled)
#   DEVICE="iPhone 18 Pro" ios/run.sh   pick another simulator (default: iPhone 17, else the first iPhone)
set -e
STYLED=
if [ "$1" = "--styled" ]; then STYLED=1; shift; fi
cd "$(dirname "$0")"
if [ -z "$DEVICE" ]; then
	DEVICES="$(xcrun simctl list devices available)"
	if echo "$DEVICES" | grep -q "iPhone 17 ("; then DEVICE="iPhone 17"
	else DEVICE="$(echo "$DEVICES" | grep -m1 -o 'iPhone[^(]*' | sed 's/ *$//')"; fi
fi
echo "Simulator: $DEVICE"
BUNDLE_ID=dev.svelte-appkit.demo

(cd ../js && pnpm install --silent && pnpm build >/dev/null)
if [ -n "$STYLED" ]; then (cd ../js && pnpm build:styled >/dev/null && cp dist-styled/app.js dist/app.js); fi
xcodegen generate --quiet
xcodebuild -project SvelteUIKitDemo.xcodeproj -scheme SvelteUIKitDemo \
	-destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath build -quiet build
APP=build/Build/Products/Debug-iphonesimulator/SvelteUIKitDemo.app

xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl install "$DEVICE" "$APP"

if [ "$1" = "--self-test" ]; then
	mkdir -p "$2"
	DIR="$(cd "$2" && pwd)"
	rm -f "$DIR/tree.txt"
	# The network step talks to tools/test-server.mjs; the simulator shares the Mac's network.
	PORT="${SELFTEST_PORT:-8787}"
	node ../tools/test-server.mjs "$PORT" >/dev/null &
	SERVER=$!
	trap 'kill $SERVER 2>/dev/null' EXIT
	sleep 0.5
	# The simulator runs the app as a local process, so it can write straight into $DIR.
	SIMCTL_CHILD_SELFTEST_DIR="$DIR" SIMCTL_CHILD_SELFTEST_SERVER="http://127.0.0.1:$PORT" xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" "$BUNDLE_ID"
	tail -1 "$DIR/tree.txt" | grep -q PASS
else
	open -a Simulator
	xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID"
fi
