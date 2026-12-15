package dev.svelteappkit.demo

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.CompoundButton
import android.widget.EditText
import android.widget.ScrollView
import android.widget.TextView
import java.io.File

/**
 * Clicks through js/src/App.svelte, checking the native view tree after each step, and writes
 * `<step>.png` and `tree.txt` (ending in PASS or FAIL) to `dir`.
 *
 * A Kotlin port of SvelteNativeCore/SelfTestScript.swift: same steps, same checks. Keep them in
 * step until the script moves to JS, shared by every platform.
 */
class SelfTest(private val activity: Activity, private val tree: AndroidTree, private val dir: File) {
    private val handler = Handler(Looper.getMainLooper())
    private val failures = mutableListOf<String>()
    private val log = StringBuilder()
    private val window: View get() = activity.window.decorView
    private val density get() = activity.resources.displayMetrics.density

    fun run() {
        dir.mkdirs()
        dir.listFiles()?.forEach { it.delete() }
        val steps: List<Pair<String, () -> Unit>> = listOf(
            "1-initial" to {},
            "2-plus-twice" to { click("+"); click("+") },
            "3-two-todos" to {
                ok(type("Buy milk"), "type"); click("Add")
                ok(type("Call the choir"), "type"); ok(submit(), "submit")
            },
            "4-removed-first" to { click("Remove") },
            "5-minus-three" to { click("−"); click("−"); click("−") },
            "6-twenty-more" to { click("Add 20") },
            "7-scrolled-to-end" to { ok(scrollToEnd(), "no scroll view") },
            "8-counter-hidden" to { ok(flipToggle(), "no toggle") },
            "9-counter-shown" to { ok(flipToggle(), "no toggle") },
            "10-slider-dragged" to { ok(slide(21.6, release = false), "no slider") },
            "11-slider-released" to { ok(slide(null, release = true), "no slider") },
        )
        var delay = 1000L
        for ((name, action) in steps) {
            handler.postDelayed({
                action()
                // Let the renderer's flush and the layout pass run before capturing.
                handler.postDelayed({ capture(name) }, 300)
            }, delay)
            delay += 700
        }
        handler.postDelayed({ finish() }, delay + 300)
    }

    private fun ok(success: Boolean, message: String) {
        if (!success) failures += message
    }

    private fun click(title: String) = ok(clickButton(title), "no button \"$title\"")

    private fun capture(step: String) {
        val tree = tree.describe()
        log.append("── $step\n$tree")
        fun expect(fragment: String) = ok(tree.contains(fragment), "$step: missing $fragment")
        fun absent(fragment: String) = ok(!tree.contains(fragment), "$step: unexpected $fragment")
        when (step) {
            "1-initial" -> {
                expect("\"Count: 0\""); expect("\"Nothing to do.\""); absent("Positive")
                expect("<img> "); expect("loaded 64×64"); expect("· logo 64×64\"")
                expect("<toggle> "); expect("] checked")
                expect("<slider> "); expect("] value 15"); expect("\"Text size 15\"")
            }
            "2-plus-twice" -> { expect("\"Count: 2\""); expect("\"Positive\"") }
            "3-two-todos" -> {
                expect("\"Buy milk\""); expect("\"Call the choir\""); absent("Nothing to do.")
                expect("\"2 to-do(s)")
                ok(field()?.text?.toString() == "", "$step: input not cleared")
            }
            "4-removed-first" -> { absent("\"Buy milk\""); expect("\"Call the choir\""); expect("\"1 to-do(s)") }
            "5-minus-three" -> { expect("\"Count: -1\""); expect("\"Negative\"") }
            "6-twenty-more" -> {
                expect("\"Item 20\""); expect("\"21 to-do(s)")
                val scroll = scrollView()
                if (scroll != null) {
                    val visible = scroll.height / density
                    val content = scroll.column.height / density
                    ok(content > visible + 1, "$step: list doesn't overflow its scroll view ($visible, $content)")
                    ok(visible > 40, "$step: scroll view has no room ($visible)")
                } else {
                    ok(false, "$step: no scroll view")
                }
                ok(isFullyVisible("21 to-do(s)"), "$step: footer pushed off screen")
                ok(isFullyVisible("Call the choir"), "$step: first item hidden")
                ok(!isFullyVisible("Item 20"), "$step: last item visible before scrolling")
            }
            "7-scrolled-to-end" -> {
                ok(isFullyVisible("Item 20"), "$step: last item not visible after scrolling")
                ok(!isFullyVisible("Call the choir"), "$step: first item still visible after scrolling")
                ok(isFullyVisible("21 to-do(s)"), "$step: footer pushed off screen")
            }
            "8-counter-hidden" -> { expect("] unchecked"); absent("Count:"); absent("\"Negative\"") }
            "9-counter-shown" -> { expect("] checked"); expect("\"Count: -1\""); expect("\"Negative\"") }
            "10-slider-dragged" -> { expect("] value 22"); expect("\"Text size 22 …\"") }
            "11-slider-released" -> { expect("] value 22"); expect("\"Text size 22\"") }
        }
        snapshot(File(dir, "$step.png"))
    }

    private fun finish() {
        log.append(if (failures.isEmpty()) "\nPASS\n" else "\nFAIL\n" + failures.joinToString("\n") { "- $it" } + "\n")
        File(dir, "tree.txt").writeText(log.toString())
        Log.i("SvelteNative", if (failures.isEmpty()) "self-test PASS" else "self-test FAIL: $failures")
        activity.finishAndRemoveTask()
    }

    // MARK: the driver: the real Android controls, through their own listeners

    private inline fun <reified T : View> controls(): List<T> = allViews(window).filterIsInstance<T>()

    private fun allViews(view: View): List<View> =
        listOf(view) + ((view as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { allViews(g.getChildAt(it)) } } ?: emptyList())

    private fun field(): EditText? = controls<EditText>().firstOrNull()

    private fun clickButton(title: String): Boolean {
        val button = controls<Button>().firstOrNull { it !is CompoundButton && it.text.toString() == title } ?: return false
        return button.performClick()
    }

    private fun type(text: String): Boolean {
        val field = field() ?: return false
        field.setText(text) // fires the text watcher, as typing does
        return true
    }

    private fun submit(): Boolean {
        val field = field() ?: return false
        field.onEditorAction(EditorInfo.IME_ACTION_DONE) // the keyboard's Done key
        return true
    }

    private fun scrollView(): ScrollBox? = controls<ScrollBox>().firstOrNull()

    private fun scrollToEnd(): Boolean {
        val scroll = scrollView() ?: return false
        scroll.scrollTo(0, scroll.column.height - scroll.height)
        return true
    }

    private fun flipToggle(): Boolean {
        val toggle = controls<NodeSwitch>().firstOrNull() ?: return false
        toggle.performClick() // toggles, then the checked-change listener (true only with a click listener)
        return true
    }

    private fun slide(value: Double?, release: Boolean): Boolean {
        val slider = controls<NodeSlider>().firstOrNull() ?: return false
        value?.let { slider.dragTo(it) }
        if (release) slider.release()
        return true
    }

    /** Is a text label containing `text` entirely on screen, and not clipped by a scroll view? */
    private fun isFullyVisible(text: String): Boolean = controls<TextView>().any { label ->
        if (label is Button || label is EditText) return@any false
        if (!label.text.contains(text) || !label.isShown || label.width == 0) return@any false
        val rect = windowRect(label).apply { inset(1, 1) }
        if (!Rect(0, 0, window.width, window.height).contains(rect)) return@any false
        var ancestor = label.parent
        while (ancestor is View) {
            if (ancestor is ScrollView && !windowRect(ancestor).contains(rect)) return@any false
            ancestor = ancestor.parent
        }
        true
    }

    private fun windowRect(view: View): Rect {
        val at = IntArray(2)
        view.getLocationInWindow(at)
        return Rect(at[0], at[1], at[0] + view.width, at[1] + view.height)
    }

    private fun snapshot(file: File) {
        val bitmap = Bitmap.createBitmap(window.width, window.height, Bitmap.Config.ARGB_8888)
        window.draw(Canvas(bitmap))
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
