package dev.svelteappkit

import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.widget.LinearLayout

/**
 * `sortable` on a box: press and hold a child, drag it along the box's axis, drop it. The child is only
 * moved with its translation while dragging and goes back afterwards: the app reorders its list and Svelte
 * moves the views. On drop, [onReorder] (from, to): indices among the children, `to` by the rule in
 * packages/svelte-appkit/src/sortable.ts (how many other children's centres are before the dragged one's).
 *
 * The box calls [intercept] from onInterceptTouchEvent and [touch] from onTouchEvent.
 */
class Sortable(private val box: LinearLayout) {
    var onReorder: ((Int, Int) -> Unit)? = null

    private val slop = ViewConfiguration.get(box.context).scaledTouchSlop
    private var pending: View? = null
    private var dragged: View? = null
    private var downX = 0f
    private var downY = 0f
    private val startDrag = Runnable {
        val view = pending ?: return@Runnable
        pending = null
        dragged = view
        box.parent?.requestDisallowInterceptTouchEvent(true) // a ScrollView around must not take the drag
        view.translationZ = 8f * box.resources.displayMetrics.density
        view.alpha = 0.85f
        box.performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
    }

    private val horizontal get() = box.orientation == LinearLayout.HORIZONTAL

    private fun childAt(x: Float, y: Float): View? =
        (0 until box.childCount).map { box.getChildAt(it) }.firstOrNull {
            it.visibility != View.GONE && x >= it.left && x < it.right && y >= it.top && y < it.bottom
        }

    private fun cancelPending() {
        box.removeCallbacks(startDrag)
        pending = null
    }

    /** onInterceptTouchEvent: after the long press, take every touch from the children. */
    fun intercept(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                cancelPending()
                downX = event.x
                downY = event.y
                pending = childAt(event.x, event.y)
                if (pending != null) box.postDelayed(startDrag, ViewConfiguration.getLongPressTimeout().toLong())
            }
            MotionEvent.ACTION_MOVE ->
                if (dragged == null && (Math.abs(event.x - downX) > slop || Math.abs(event.y - downY) > slop)) cancelPending()
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                cancelPending()
                // The drop can come before the box ever sees it in onTouchEvent (no move after the press).
                if (dragged != null) finish(event.actionMasked == MotionEvent.ACTION_UP)
            }
        }
        return dragged != null
    }

    /** onTouchEvent: follow the finger, drop on release. */
    fun touch(event: MotionEvent): Boolean {
        val view = dragged ?: return false
        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                if (horizontal) view.translationX = event.x - downX else view.translationY = event.y - downY
            }
            MotionEvent.ACTION_UP -> finish(true)
            MotionEvent.ACTION_CANCEL -> finish(false)
        }
        return true
    }

    private fun finish(commit: Boolean) {
        val view = dragged ?: return
        dragged = null
        val children = (0 until box.childCount).map { box.getChildAt(it) }
        val from = children.indexOf(view)
        // left/top ignore the translation: the child's place in the layout. Add what it was dragged by.
        val centres = children.map { if (horizontal) (it.left + it.right) / 2f else (it.top + it.bottom) / 2f }
        val moved = if (horizontal) view.translationX else view.translationY
        view.animate().translationX(0f).translationY(0f).translationZ(0f).alpha(1f).setDuration(150).start()
        if (!commit || from < 0) return
        val draggedCentre = centres[from] + moved
        val to = centres.withIndex().count { (i, c) -> i != from && c < draggedCentre }
        if (to != from) onReorder?.invoke(from, to)
    }
}
