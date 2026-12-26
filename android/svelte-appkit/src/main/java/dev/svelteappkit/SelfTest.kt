package dev.svelteappkit

import android.app.Activity
import android.app.UiModeManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.CompoundButton
import android.widget.EditText
import android.widget.HorizontalScrollView
import android.widget.ScrollView
import android.widget.TextView
import java.io.File

/**
 * Runs the shared self-test (js/src/selftest.ts) with the real Android controls: answers its
 * `__native.test(command, arg)` calls, writes `<step>.png` and `tree.txt` (ending in PASS or FAIL)
 * to `dir`, then closes the app. The Android counterpart of AppKitTestDriver / UIKitTestDriver.
 */
class SelfTest(
    private val activity: Activity,
    private val tree: AndroidTree,
    private val runtime: JSRuntime,
    private val dir: File,
    /** tools/test-server.mjs, for the network step. */
    private val server: String?,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val window: View get() = activity.window.decorView
    private val density get() = activity.resources.displayMetrics.density

    fun run() {
        dir.mkdirs()
        dir.listFiles()?.forEach { it.delete() }
        runtime.startSelfTest(server, ::handle)
    }

    private fun handle(command: String, arg: Any?): Any? {
        val text = arg?.toString() ?: ""
        return when (command) {
            "click" -> clickButton(text)
            "focus" -> { placeholder = text; field() != null }
            "type" -> type(text)
            "submit" -> submit()
            "inputValue" -> field()?.text?.toString()
            "tree" -> tree.describe()
            "visible" -> isFullyVisible(text)
            "scrollToEnd" -> scrollToEnd()
            "scrollRowToEnd" -> scrollRowToEnd()
            "flipToggle" -> flipToggle()
            "slide" -> slide((arg as? Number)?.toDouble(), release = false)
            "release" -> slide(null, release = true)
            "pick" -> controls<NodeSelect>().firstOrNull()?.pick(text) ?: false
            "scrollMetrics" -> scrollView()?.let {
                "{\"visible\":${it.height / density},\"content\":${it.column.height / density}}"
            } ?: ""
            "appearance" -> setAppearance(text)
            "hover" -> hover(text)
            "snapshot" -> { snapshot(File(dir, "$text.png")); true }
            "finish" -> {
                File(dir, "tree.txt").writeText(text)
                Log.i("SvelteNative", "self-test " + text.trimEnd().lines().takeLastWhile { !it.startsWith("──") }.joinToString(" "))
                // Leave the JS call first, then close.
                handler.post { activity.finishAndRemoveTask() }
                true
            }
            else -> { Log.w("SvelteNative", "self-test: unknown command $command"); null }
        }
    }

    // MARK: the driver: the real Android controls, through their own listeners

    private inline fun <reified T : View> controls(): List<T> = allViews(window).filterIsInstance<T>()

    private fun allViews(view: View): List<View> =
        listOf(view) + ((view as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { allViews(g.getChildAt(it)) } } ?: emptyList())

    private var placeholder = ""
    private fun field(): EditText? =
        controls<EditText>().firstOrNull { placeholder.isEmpty() || it.hint?.toString() == placeholder }

    /** A button titled `title`, or a box with an `onclick` that holds a label with that text (or an icon with that `alt`). */
    private fun clickButton(title: String): Boolean {
        val button = controls<Button>().firstOrNull { it !is CompoundButton && it.text.toString() == title }
        if (button != null) return button.performClick()
        val box = controls<BoxLayout>().firstOrNull { box ->
            box.hasOnClickListeners() && allViews(box).any { (it is TextView && it.text.toString() == title) || (it is ImageBox && it.contentDescription?.toString() == title) }
        } ?: return false
        return box.performClick()
    }

    /** `dark`, `light` or `auto` (the system's), for this app only. Arrives as a configuration change. */
    private fun setAppearance(name: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        activity.getSystemService(UiModeManager::class.java).setApplicationNightMode(
            when (name) {
                "dark" -> UiModeManager.MODE_NIGHT_YES
                "light" -> UiModeManager.MODE_NIGHT_NO
                else -> UiModeManager.MODE_NIGHT_AUTO
            }
        )
        return true
    }

    /** A finger on the button with this title ("" = none). */
    private fun hover(title: String): Boolean {
        val buttons = controls<Button>().filter { it !is CompoundButton }
        for (button in buttons) button.isPressed = button.text.toString() == title
        return title.isEmpty() || buttons.any { it.text.toString() == title }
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
        // After any pending layout pass (it runs before posted tasks), so the end is the final one.
        scroll.post { scroll.scrollToEnd() }
        return true
    }

    private fun scrollRowToEnd(): Boolean {
        val scroll = controls<ScrollBox>().firstOrNull { it.isRow } ?: return false
        scroll.post { scroll.scrollToEnd() }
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
            if ((ancestor is ScrollView || ancestor is HorizontalScrollView) && !windowRect(ancestor).contains(rect)) return@any false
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
