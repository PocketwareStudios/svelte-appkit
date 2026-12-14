// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "SvelteNative",
	platforms: [.macOS(.v14), .iOS(.v17)],
	products: [
		// Shared by the macOS app (below) and the iOS app (ios/project.yml).
		.library(name: "SvelteNativeCore", targets: ["SvelteNativeCore"]),
		.executable(name: "SvelteAppKit", targets: ["SvelteAppKit"])
	],
	targets: [
		// JavaScriptCore runtime, the op protocol and the self-test script: no UI framework.
		.target(name: "SvelteNativeCore", swiftSettings: [.swiftLanguageMode(.v5)]),
		.executableTarget(
			name: "SvelteAppKit",
			dependencies: ["SvelteNativeCore"],
			// app.js is the Svelte bundle, copied here by ./run.sh (built from js/).
			resources: [.copy("Resources/app.js")],
			swiftSettings: [.swiftLanguageMode(.v5)]
		)
	]
)
