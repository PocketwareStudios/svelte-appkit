#if os(macOS)
import AppKit

/// `sortable` on a box: press and hold a child, drag it along the box's axis, drop it. The child's frame is
/// only moved while dragging; a layout pass afterwards puts it back, since the app reorders its list and
/// Svelte moves the views. On drop, `onReorder(from, to)` (indices among the arranged children, `to` by the
/// rule in packages/svelte-appkit/src/sortable.ts: how many other children's centres are before the dragged one's).
final class Sortable: NSObject {
	var onReorder: ((Int, Int) -> Void)?
	private weak var stack: NSStackView?
	private let press = NSPressGestureRecognizer()
	private var dragged: NSView?
	private var start = CGPoint.zero
	private var origin = CGPoint.zero

	init(stack: NSStackView) {
		self.stack = stack
		super.init()
		press.minimumPressDuration = 0.35
		press.allowableMovement = 100_000 // dragging is the point
		press.target = self
		press.action = #selector(handle(_:))
		stack.addGestureRecognizer(press)
	}

	func detach() {
		finish(commit: false)
		stack?.removeGestureRecognizer(press)
	}

	@objc private func handle(_ gesture: NSPressGestureRecognizer) {
		guard let stack else { return }
		let point = gesture.location(in: stack) // BoxView is flipped: y grows downwards, like the layout
		switch gesture.state {
		case .began:
			guard let view = stack.arrangedSubviews.first(where: { !$0.isHidden && $0.frame.contains(point) }) else { return }
			dragged = view
			start = point
			origin = view.frame.origin
			view.wantsLayer = true
			view.layer?.zPosition = 100 // above the siblings it passes
			view.alphaValue = 0.85
		case .changed:
			guard let view = dragged else { return }
			let horizontal = stack.orientation == .horizontal
			view.frame.origin = CGPoint(x: origin.x + (horizontal ? point.x - start.x : 0), y: origin.y + (horizontal ? 0 : point.y - start.y))
		case .ended:
			finish(commit: true)
		default:
			finish(commit: false)
		}
	}

	private func finish(commit: Bool) {
		guard let stack, let view = dragged else { return }
		dragged = nil
		let children = stack.arrangedSubviews
		let horizontal = stack.orientation == .horizontal
		let from = children.firstIndex(of: view)
		// The others keep their layout frames; the dragged one's frame is where it was dragged to.
		let centres = children.map { horizontal ? $0.frame.midX : $0.frame.midY }
		view.layer?.zPosition = 0
		view.alphaValue = 1
		stack.needsLayout = true // back to its place (the app's reorder then moves the views)
		stack.layoutSubtreeIfNeeded()
		guard commit, let from else { return }
		let draggedCentre = centres[from]
		let to = centres.enumerated().filter { $0.offset != from && $0.element < draggedCentre }.count
		if to != from { onReorder?(from, to) }
	}
}
#endif
