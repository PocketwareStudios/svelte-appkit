#!/bin/sh
# Builds the Svelte bundle and the Android app, then runs it on an emulator or a connected device.
#   android/run.sh                    install and open it
#   android/run.sh --self-test <dir>  click through the demo, pull the PNGs + view tree into <dir>, exit 0/1
#   android/run.sh --styled [--self-test <dir>]  the same for the styled demo (js/src/styled)
#   AVD=Pixel_9 android/run.sh        boot this emulator if no device is connected (default: the first AVD)
set -e
STYLED=
if [ "$1" = "--styled" ]; then STYLED=1; shift; fi
cd "$(dirname "$0")"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ADB="$ANDROID_HOME/platform-tools/adb"
PKG=dev.svelteappkit.demo
[ -f local.properties ] || echo "sdk.dir=$ANDROID_HOME" > local.properties

(cd ../js && pnpm install --silent && pnpm build >/dev/null)
if [ -n "$STYLED" ]; then (cd ../js && pnpm build:styled >/dev/null && cp dist-styled/app.js dist/app.js); fi
mkdir -p app/src/main/assets
cp ../js/dist/app.js app/src/main/assets/app.js
./gradlew -q assembleDebug

if ! "$ADB" get-state >/dev/null 2>&1; then
	AVD="${AVD:-$("$ANDROID_HOME/emulator/emulator" -list-avds | head -1)}"
	echo "Booting emulator $AVD"
	"$ANDROID_HOME/emulator/emulator" -avd "$AVD" -no-snapshot-save -no-audio -no-boot-anim >/dev/null 2>&1 &
	"$ADB" wait-for-device
	until [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; do sleep 2; done
fi
"$ADB" install -r -t app/build/outputs/apk/debug/app-debug.apk >/dev/null

if [ "$1" = "--self-test" ]; then
	mkdir -p "$2"
	DIR="$(cd "$2" && pwd)"
	rm -f "$DIR"/*.png "$DIR/tree.txt"
	"$ADB" shell run-as $PKG rm -rf files/selftest
	# Installing an update relaunches a running app without our extra: stop it, then start the test.
	sleep 2
	"$ADB" shell am force-stop $PKG
	# The network step talks to tools/test-server.mjs on this machine, reached through adb reverse.
	PORT="${SELFTEST_PORT:-8787}"
	node ../tools/test-server.mjs "$PORT" >/dev/null &
	SERVER=$!
	trap 'kill $SERVER 2>/dev/null' EXIT
	"$ADB" reverse tcp:$PORT tcp:$PORT >/dev/null
	"$ADB" shell am start -W -n $PKG/.MainActivity --ez selftest true --es server "http://127.0.0.1:$PORT" >/dev/null
	# Wait for the app to write its verdict (the last line of tree.txt).
	for _ in $(seq 60); do
		"$ADB" shell run-as $PKG ls files/selftest 2>/dev/null | grep -q tree.txt && break
		sleep 1
	done
	for f in $("$ADB" shell run-as $PKG ls files/selftest | tr -d '\r'); do
		"$ADB" exec-out run-as $PKG cat "files/selftest/$f" > "$DIR/$f"
	done
	cat "$DIR/tree.txt"
	tail -1 "$DIR/tree.txt" | grep -q PASS
else
	"$ADB" shell am start -n $PKG/.MainActivity >/dev/null
fi
