// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "SvelteAppKit",
	platforms: [.macOS(.v14)],
	targets: [
		.executableTarget(
			name: "SvelteAppKit",
			// app.js is the Svelte bundle, copied here by ./run.sh (built from js/).
			resources: [.copy("Resources/app.js")],
			swiftSettings: [.swiftLanguageMode(.v5)]
		)
	]
)
