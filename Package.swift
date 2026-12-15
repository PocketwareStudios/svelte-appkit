// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "SvelteNative",
	platforms: [.macOS(.v14), .iOS(.v17)],
	products: [
		// What an app depends on: SvelteAppKit on macOS, SvelteUIKit on iOS. Each brings SvelteHost
		// and re-exports SvelteNativeCore.
		.library(name: "SvelteAppKit", targets: ["SvelteAppKit"]),
		.library(name: "SvelteUIKit", targets: ["SvelteUIKit"]),
		.library(name: "SvelteNativeCore", targets: ["SvelteNativeCore"]),
		// The macOS demo (./run.sh). The iOS demo is ios/.
		.executable(name: "SvelteAppKitDemo", targets: ["SvelteAppKitDemo"])
	],
	targets: [
		// JavaScriptCore runtime, the op protocol, networking and the self-test bridge: no UI framework.
		.target(name: "SvelteNativeCore", swiftSettings: [.swiftLanguageMode(.v5)]),
		.target(name: "SvelteAppKit", dependencies: ["SvelteNativeCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
		.target(name: "SvelteUIKit", dependencies: ["SvelteNativeCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
		.executableTarget(
			name: "SvelteAppKitDemo",
			dependencies: ["SvelteAppKit"],
			// app.js is the Svelte bundle, copied here by ./run.sh (built from js/).
			resources: [.copy("Resources/app.js")],
			swiftSettings: [.swiftLanguageMode(.v5)]
		)
	]
)
