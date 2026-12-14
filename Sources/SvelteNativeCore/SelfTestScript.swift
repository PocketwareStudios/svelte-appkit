import Foundation

/// What the self-test needs from a platform: drive its real controls and capture the screen.
public protocol SelfTestDriver: AnyObject {
	/// Taps/clicks the button with this title through the control's own action path.
	func click(_ title: String) -> Bool
	/// Puts text in the input and fires its "text changed" path.
	func type(_ text: String) -> Bool
	/// Fires the input's Return/submit path.
	func submit() -> Bool
	/// The input's current text.
	func inputValue() -> String?
	/// The native view tree as text (NativeTree.describe()).
	func describeTree() -> String
	/// Writes a PNG of the window.
	func snapshot(to url: URL)
}

/// Clicks through js/src/App.svelte, checking the native view tree after each step, writes
/// `<step>.png` and `tree.txt` to `dir`, then exits (0 when every check passed). Shared by the
/// macOS and iOS hosts so both are held to the same expectations.
public final class SelfTestScript {
	private let driver: SelfTestDriver
	private let dir: URL
	private var failures: [String] = []
	private var log = ""

	public init(driver: SelfTestDriver, dir: URL) {
		self.driver = driver
		self.dir = dir
	}

	public func run() {
		try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		let steps: [(String, () -> Void)] = [
			("1-initial", {}),
			("2-plus-twice", { [self] in click("+"); click("+") }),
			("3-two-todos", { [self] in
				ok(driver.type("Buy milk"), "type"); click("Add")
				ok(driver.type("Call the choir"), "type"); ok(driver.submit(), "submit")
			}),
			("4-removed-first", { [self] in click("Remove") }),
			("5-minus-three", { [self] in click("−"); click("−"); click("−") })
		]
		var delay = 0.6
		for (name, action) in steps {
			DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
				action()
				// Let the renderer's microtask flush and the layout pass run before capturing.
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in capture(name) }
			}
			delay += 0.5
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.2) { [self] in finish() }
	}

	private func click(_ title: String) { ok(driver.click(title), "no button \"\(title)\"") }

	private func ok(_ success: Bool, _ message: String) {
		if !success { failures.append(message) }
	}

	private func capture(_ step: String) {
		let tree = driver.describeTree()
		log += "── \(step)\n\(tree)"
		func expect(_ fragment: String) { ok(tree.contains(fragment), "\(step): missing \(fragment)") }
		func absent(_ fragment: String) { ok(!tree.contains(fragment), "\(step): unexpected \(fragment)") }
		switch step {
		case "1-initial":
			expect("\"Count: 0\""); expect("\"Nothing to do.\""); absent("Positive")
		case "2-plus-twice":
			expect("\"Count: 2\""); expect("\"Positive\"")
		case "3-two-todos":
			expect("\"Buy milk\""); expect("\"Call the choir\""); absent("Nothing to do.")
			expect("\"2 to-do(s)")
			ok(driver.inputValue() == "", "\(step): input not cleared")
		case "4-removed-first":
			absent("\"Buy milk\""); expect("\"Call the choir\""); expect("\"1 to-do(s)")
		case "5-minus-three":
			expect("\"Count: -1\""); expect("\"Negative\"")
		default: break
		}
		driver.snapshot(to: dir.appendingPathComponent("\(step).png"))
	}

	private func finish() {
		log += failures.isEmpty ? "\nPASS\n" : "\nFAIL\n" + failures.map { "- \($0)" }.joined(separator: "\n") + "\n"
		try? log.write(to: dir.appendingPathComponent("tree.txt"), atomically: true, encoding: .utf8)
		print(log)
		fflush(stdout)
		exit(failures.isEmpty ? 0 : 1)
	}
}
