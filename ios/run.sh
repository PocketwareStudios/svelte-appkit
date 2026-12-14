#!/bin/sh
# Builds the Svelte bundle and the iOS app, then runs it in the simulator.
#   ios/run.sh                    open it in the Simulator
#   ios/run.sh --self-test <dir>  click through the demo, write PNGs + the view tree to <dir>, exit 0/1
#   DEVICE="iPhone 18 Pro" ios/run.sh   pick another simulator
set -e
cd "$(dirname "$0")"
DEVICE="${DEVICE:-iPhone 17}"
BUNDLE_ID=com.pocketwarestudios.svelte-uikit

(cd ../js && pnpm install --silent && pnpm build >/dev/null)
xcodegen generate --quiet
xcodebuild -project SvelteUIKit.xcodeproj -scheme SvelteUIKit \
	-destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath build -quiet build
APP=build/Build/Products/Debug-iphonesimulator/SvelteUIKit.app

xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" >/dev/null
xcrun simctl install "$DEVICE" "$APP"

if [ "$1" = "--self-test" ]; then
	mkdir -p "$2"
	DIR="$(cd "$2" && pwd)"
	rm -f "$DIR/tree.txt"
	# The simulator runs the app as a local process, so it can write straight into $DIR.
	SIMCTL_CHILD_SELFTEST_DIR="$DIR" xcrun simctl launch --console-pty --terminate-running-process "$DEVICE" "$BUNDLE_ID"
	tail -1 "$DIR/tree.txt" | grep -q PASS
else
	open -a Simulator
	xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE_ID"
fi
