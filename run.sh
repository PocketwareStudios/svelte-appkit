#!/bin/sh
# Builds the Svelte bundle, copies it into the Swift package and runs the app.
#   ./run.sh                    open the window
#   ./run.sh --self-test <dir>  click through the demo, write snapshots + view tree, quit
set -e
cd "$(dirname "$0")"
(cd js && pnpm install --silent && pnpm build >/dev/null)
mkdir -p Sources/SvelteAppKit/Resources
cp js/dist/app.js Sources/SvelteAppKit/Resources/app.js
swift build -q
exec "$(swift build --show-bin-path)/SvelteAppKit" "$@"
