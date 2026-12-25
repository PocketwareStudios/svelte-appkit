#if os(iOS)
import UIKit

/// `sortable` on a box: press and hold a child, drag it along the box's axis, drop it. The child is only
/// moved with a transform while dragging and goes back afterwards: the app reorders its list and Svelte
/// moves the views. On drop, `onReorder(from, to)` (indices among the arranged children, `to` by the rule in
/// packages/svelte-appkit/src/sortable.ts: how many other children's centres are before the dragged one's).
final class Sortable: NSObject {
	var onReorder: ((Int, Int) -> Void)?
	private weak var stack: UIStackView?
	private let press = UILongPressGestureRecognizer()
	private var dragged: UIView?
	private var start = CGPoint.zero

	init(stack: UIStackView) {
		self.stack = stack
		super.init()
		press.minimumPressDuration = 0.35
		press.addTarget(self, action: #selector(handle(_:)))
		stack.addGestureRecognizer(press)
	}

	func detach() {
		finish(commit: false)
		stack?.removeGestureRecognizer(press)
	}

	@objc private func handle(_ gesture: UILongPressGestureRecognizer) {
		guard let stack else { return }
		let point = gesture.location(in: stack)
		switch gesture.state {
		case .began:
			guard let view = stack.arrangedSubviews.first(where: { !$0.isHidden && $0.frame.contains(point) }) else {
				gesture.isEnabled = false // nothing under the finger (a gap): give the touch up
				gesture.isEnabled = true
				return
			}
			dragged = view
			start = point
			stack.bringSubviewToFront(view)
			UIImpactFeedbackGenerator(style: .medium).impactOccurred()
			UIView.animate(withDuration: 0.12) { view.alpha = 0.85 }
		case .changed:
			guard let view = dragged else { return }
			let horizontal = stack.axis == .horizontal
			view.transform = CGAffineTransform(translationX: horizontal ? point.x - start.x : 0, y: horizontal ? 0 : point.y - start.y)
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
		let horizontal = stack.axis == .horizontal
		// `center` ignores the transform: the child's place in the layout. Add what it was dragged by.
		let moved = horizontal ? view.transform.tx : view.transform.ty
		let centres = children.map { horizontal ? $0.center.x : $0.center.y }
		let from = children.firstIndex(of: view)
		UIView.animate(withDuration: 0.15) {
			view.transform = .identity
			view.alpha = 1
		}
		guard commit, let from else { return }
		let draggedCentre = centres[from] + moved
		let to = centres.enumerated().filter { $0.offset != from && $0.element < draggedCentre }.count
		if to != from { onReorder?(from, to) }
	}
}
#endif
