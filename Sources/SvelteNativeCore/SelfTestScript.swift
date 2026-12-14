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
	/// Is a label whose text contains `text` entirely on screen (inside the window and not clipped
	/// by a scroll view)?
	func isFullyVisible(_ text: String) -> Bool
	/// The first scroll element's visible height and content height, in points.
	func scrollMetrics() -> (visible: Double, content: Double)?
	/// Scrolls the first scroll element to its end.
	func scrollToEnd() -> Bool
	/// Flips the first toggle the way a tap does (new state, then the control's action).
	func flipToggle() -> Bool
	/// Moves the first slider to `value` the way a drag does (continuous action); with `release`,
	/// ends the drag instead (the release action, at the current value).
	func slide(to value: Double?, release: Bool) -> Bool
}

/// `value` for describe(): whole numbers without decimals.
public func formatSliderValue(_ value: Double) -> String {
	value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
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
			("5-minus-three", { [self] in click("−"); click("−"); click("−") }),
			("6-twenty-more", { [self] in click("Add 20") }),
			("7-scrolled-to-end", { [self] in ok(driver.scrollToEnd(), "no scroll view") }),
			("8-counter-hidden", { [self] in ok(driver.flipToggle(), "no toggle") }),
			("9-counter-shown", { [self] in ok(driver.flipToggle(), "no toggle") }),
			("10-slider-dragged", { [self] in ok(driver.slide(to: 21.6, release: false), "no slider") }),
			("11-slider-released", { [self] in ok(driver.slide(to: nil, release: true), "no slider") })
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
			// The logo: decoded natively, then Svelte's onload handler wrote its size in the footer.
			expect("<img> "); expect("loaded 64×64"); expect("· logo 64×64\"")
			expect("<toggle> "); expect("] checked")
			expect("<slider> "); expect("] value 15"); expect("\"Text size 15\"")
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
		case "6-twenty-more":
			expect("\"Item 20\""); expect("\"21 to-do(s)")
			if let m = driver.scrollMetrics() {
				ok(m.content > m.visible + 1, "\(step): list doesn't overflow its scroll view (\(m))")
				ok(m.visible > 40, "\(step): scroll view has no room (\(m))")
			} else {
				ok(false, "\(step): no scroll view")
			}
			// The footer sits below the scroll view and stays on screen; the end of the list doesn't.
			ok(driver.isFullyVisible("21 to-do(s)"), "\(step): footer pushed off screen")
			ok(driver.isFullyVisible("Call the choir"), "\(step): first item hidden")
			ok(!driver.isFullyVisible("Item 20"), "\(step): last item visible before scrolling")
		case "7-scrolled-to-end":
			ok(driver.isFullyVisible("Item 20"), "\(step): last item not visible after scrolling")
			ok(!driver.isFullyVisible("Call the choir"), "\(step): first item still visible after scrolling")
			ok(driver.isFullyVisible("21 to-do(s)"), "\(step): footer pushed off screen")
		case "8-counter-hidden":
			// Native switch → onchange → Svelte state → {#if} removes the counter's views.
			expect("] unchecked"); absent("Count:"); absent("\"Negative\"")
		case "9-counter-shown":
			// Recreated from Svelte state: the count survived while hidden.
			expect("] checked"); expect("\"Count: -1\""); expect("\"Negative\"")
		case "10-slider-dragged":
			// Snapped to step 1 natively; oninput ran, onchange not yet (hence the "…").
			expect("] value 22"); expect("\"Text size 22 …\"")
		case "11-slider-released":
			expect("] value 22"); expect("\"Text size 22\"")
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
