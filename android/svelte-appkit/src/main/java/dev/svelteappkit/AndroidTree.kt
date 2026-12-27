package dev.svelteappkit

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.Base64
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Spinner
import android.widget.Switch
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject
import java.net.URL
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * The Android view layer: one classic Android view per node id. The counterpart of UIKitTree.swift
 * and AppKitTree.swift, with the same elements and attributes (see the README).
 *
 * - `root` (id 0) and `box`: [BoxLayout] (a LinearLayout); `grow` is the child's layout weight
 * - `scroll`: [ScrollBox], a ScrollView around a column (`direction="row"`: a HorizontalScrollView)
 * - `text` / `label`: TextView; `button`: Button; `input`: EditText
 * - `overlay`: a [BoxLayout] on the frame above the root, over a [ScrimView] (edge, x, y, scrim; fires `close`)
 * - `select`: [NodeSelect] (Spinner); `slider`: [NodeSlider] (SeekBar); `toggle`: [NodeSwitch] (Switch); `img`: [ImageBox] (ImageView)
 *
 * With a styling engine, `class` adds the attributes of NativeStyle (packages/svelte-appkit/src/style.d.ts):
 * see [Paint] for how they are drawn.
 *
 * Sizes from JS (gap, padding, width, ...) are dp; text sizes are sp.
 */
class AndroidTree(private val context: Context, root: BoxLayout) {
    private val views = HashMap<Int, View>()
    private val kinds = HashMap<Int, String>()
    private val ids = HashMap<View, Int>()
    private val grows = HashSet<Int>()
    private val widths = HashMap<Int, Int>()
    private val heights = HashMap<Int, Int>()
    /** `maxwidth` of each box, in px (a child of a column: at most this wide, centered when the column is wider). */
    private val maxWidths = HashMap<Int, Int>()
    private val paints = HashMap<Int, Paint>()

    /** The `overlay` panels (in [views], but on the root's parent frame, not in a stack), with their scrim, edge and offsets. */
    private val overlayIds = HashSet<Int>()
    private val scrims = HashMap<Int, ScrimView>()
    private val overlayEdge = HashMap<Int, String>()
    private val overlayX = HashMap<Int, Double>()
    private val overlayY = HashMap<Int, Double>()

    /** Set once the JS runtime exists (events go back through it). */
    var onEvent: ((Int, String, Map<String, Any?>) -> Unit)? = null

    init {
        views[0] = root
        kinds[0] = "root"
        ids[root] = 0
        root.onThemeChange = ::applyTheme
        // The panels keep clear of the system bars the root pads itself by
        root.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> for (id in overlayIds) placeOverlay(id) }
    }

    /**
     * The system switched between light and dark, and the activity handles it itself (`uiMode` in its
     * `configChanges`): every view resolves its colors again, the system's included.
     */
    private fun applyTheme() {
        for (paint in paints.values) paint.apply()
        for (view in views.values) if (view is ImageBox) view.applyTint() // a light-dark tint resolves again
        paintScreen()
    }

    /** The outer box stops at the system bars: its background continues behind them. */
    private fun paintScreen() {
        val only = if (root.childCount == 1) ids[root.getChildAt(0)]?.let { paints[it] } else null
        val color = only?.background?.let { context.resolveColor(it) }
        if (color != null) root.setBackgroundColor(color)
        else root.background = context.obtainStyledAttributes(intArrayOf(android.R.attr.windowBackground)).let { a ->
            a.getDrawable(0).also { a.recycle() }
        }
    }

    val root: BoxLayout get() = views[0] as BoxLayout

    private fun dp(value: Double): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), context.resources.displayMetrics).roundToInt()

    private fun toDp(px: Int): Int = (px / context.resources.displayMetrics.density).roundToInt()

    /** The layout holding a container's children: the box itself, or the column of a scroll. */
    private fun stack(id: Int): BoxLayout? = views[id] as? BoxLayout ?: (views[id] as? ScrollBox)?.column

    // MARK: ops

    /** Applies one batch from JS: `[op, id, ...args]` arrays. */
    fun apply(ops: JSONArray) {
        for (i in 0 until ops.length()) {
            val op = ops.optJSONArray(i) ?: continue
            val id = op.optInt(1, -1)
            when (op.optString(0)) {
                "create" -> create(id, op.optString(2, "box"))
                "attr" -> setAttribute(id, op.optString(2), AttrValue(if (op.length() > 3) op.opt(3) else null))
                "text" -> setText(id, op.optString(2))
                "children" -> {
                    val list = op.optJSONArray(2) ?: JSONArray()
                    setChildren(id, (0 until list.length()).map { list.getInt(it) })
                }
                "release" -> release(id)
                else -> Log.w("SvelteNative", "unknown op ${op.optString(0)}")
            }
        }
    }

    private fun create(id: Int, kind: String) {
        val view: View = when (kind) {
            "scroll" -> ScrollBox(context).also { ids[it.column] = id }
            "text", "label" -> TextView(context)
            "button" -> newButton(context).apply {
                setOnClickListener { onEvent?.invoke(id, "click", emptyMap()) }
            }
            "img" -> ImageBox(context)
            "slider" -> NodeSlider(context).apply {
                onInput = { onEvent?.invoke(id, "input", mapOf("value" to it)) }
                onChange = { onEvent?.invoke(id, "change", mapOf("value" to it)) }
            }
            "webview" -> NodeWebView(context).apply {
                onEvent = { type, payload -> this@AndroidTree.onEvent?.invoke(id, type, payload) }
            }
            "select" -> NodeSelect(context).apply {
                onChange = { onEvent?.invoke(id, "change", mapOf("value" to it)) }
            }
            "toggle" -> NodeSwitch(context).apply {
                setOnCheckedChangeListener { _, checked ->
                    if (!fromJS) onEvent?.invoke(id, "change", mapOf("checked" to checked))
                }
            }
            "textarea" -> NodeField(context).apply {
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                setHorizontallyScrolling(false)
                gravity = Gravity.TOP or Gravity.START
                minLines = 3
                maxLines = 3
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                    override fun afterTextChanged(s: Editable?) {
                        if (!fromJS) onEvent?.invoke(id, "input", mapOf("value" to s.toString()))
                    }
                })
            }
            "input" -> NodeField(context).apply {
                isSingleLine = true
                inputType = InputType.TYPE_CLASS_TEXT
                imeOptions = EditorInfo.IME_ACTION_DONE
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                    override fun afterTextChanged(s: Editable?) {
                        if (!fromJS) onEvent?.invoke(id, "input", mapOf("value" to s.toString()))
                    }
                })
                setOnEditorActionListener { _, _, _ ->
                    onEvent?.invoke(id, "submit", mapOf("value" to text.toString()))
                    true
                }
            }
            "overlay" -> {
                scrims[id] = ScrimView(context).also { it.onTap = { onEvent?.invoke(id, "close", emptyMap()) } }
                overlayIds.add(id)
                BoxLayout(context)
            }
            else -> BoxLayout(context) // box, and unknown tags
        }
        views[id] = view
        kinds[id] = kind
        ids[view] = id
        paints[id] = Paint(context, view).also { if (kind == "text" || kind == "label") it.apply() }
    }

    private fun release(id: Int) {
        val view = views.remove(id) ?: return
        if (overlayIds.remove(id)) {
            scrims.remove(id)?.let { (it.parent as? ViewGroup)?.removeView(it) }
            overlayEdge.remove(id)
            overlayX.remove(id)
            overlayY.remove(id)
        }
        (view as? ScrollBox)?.let { ids.remove(it.column) }
        (view.parent as? ViewGroup)?.removeView(view)
        ids.remove(view)
        kinds.remove(id)
        grows.remove(id)
        widths.remove(id)
        heights.remove(id)
        maxWidths.remove(id)
        paints.remove(id)
    }

    private fun setText(id: Int, text: String) {
        (views[id] as? TextView)?.let { if (it !is EditText) it.text = text }
    }

    private fun setChildren(id: Int, allChildren: List<Int>) {
        val stack = stack(id) ?: return
        // An overlay child is not laid out in its parent: it sits on the frame above the root.
        val children = allChildren.filter { it !in overlayIds }
        for (overlay in allChildren) if (overlay in overlayIds) attachOverlay(overlay)
        val wanted = children.mapNotNull { views[it] }
        val current = (0 until stack.childCount).map { stack.getChildAt(it) }
        if (current != wanted) {
            stack.removeAllViews()
            for (view in wanted) {
                (view.parent as? ViewGroup)?.removeView(view)
                stack.addView(view)
            }
        }
        layoutChildren(stack)
        if (id == 0) paintScreen()
    }

    /**
     * Each child's LayoutParams from its parent's direction and align and its own grow/width/height.
     * Like NSStackView and CSS flexbox: children keep their natural size along the axis unless they
     * grow; across it, a column fills by default and a row centers.
     */
    private fun layoutChildren(stack: BoxLayout) {
        val row = stack.orientation == LinearLayout.HORIZONTAL
        val align = stack.align ?: if (row) "center" else "fill"
        stack.maxWidths.clear()
        for (i in 0 until stack.childCount) {
            val child = stack.getChildAt(i)
            val id = ids[child] ?: continue
            val grow = id in grows
            val w = widths[id]
            val h = heights[id]
            val lp = LinearLayout.LayoutParams(WRAP, WRAP)
            lp.weight = if (grow) 1f else 0f
            if (row) {
                lp.width = w ?: if (grow) 0 else WRAP
                lp.height = h ?: if (align == "fill") MATCH else WRAP
                lp.gravity = when (align) {
                    "start" -> Gravity.TOP
                    "end" -> Gravity.BOTTOM
                    "center" -> Gravity.CENTER_VERTICAL
                    else -> Gravity.NO_GRAVITY
                }
            } else {
                lp.height = h ?: if (grow) 0 else WRAP
                lp.width = w ?: if (align == "fill") MATCH else WRAP
                lp.gravity = when (align) {
                    "start" -> Gravity.START
                    "end" -> Gravity.END
                    "center" -> Gravity.CENTER_HORIZONTAL
                    else -> Gravity.NO_GRAVITY
                }
            }
            child.layoutParams = lp
            // BoxLayout.onMeasure caps it once the column's width is known
            if (!row && align == "fill" && w == null) maxWidths[id]?.let { stack.maxWidths[child] = it }
        }
    }

    /** Puts an overlay's scrim and panel on the frame above the root and places the panel. */
    private fun attachOverlay(id: Int) {
        val panel = views[id] ?: return
        val scrim = scrims[id] ?: return
        val frame = root.parent as? FrameLayout ?: return
        if (panel.parent !== frame) {
            (scrim.parent as? ViewGroup)?.removeView(scrim)
            (panel.parent as? ViewGroup)?.removeView(panel)
            frame.addView(scrim, FrameLayout.LayoutParams(MATCH, MATCH))
            frame.addView(panel)
        }
        placeOverlay(id)
    }

    /** The panel's size and place from its edge: a drawer (left, right), a bar (top, bottom), a corner popup or the middle. */
    private fun placeOverlay(id: Int) {
        val panel = views[id] ?: return
        if (panel.parent !is FrameLayout) return
        val width = widths[id]
        val height = heights[id]
        val x = dp(overlayX[id] ?: 0.0)
        val y = dp(overlayY[id] ?: 0.0)
        val lp = when (overlayEdge[id]) {
            "left" -> FrameLayout.LayoutParams(width ?: WRAP, height ?: MATCH, Gravity.START or Gravity.TOP)
            "right" -> FrameLayout.LayoutParams(width ?: WRAP, height ?: MATCH, Gravity.END or Gravity.TOP)
            "top" -> FrameLayout.LayoutParams(width ?: MATCH, height ?: WRAP, Gravity.TOP)
            "bottom" -> FrameLayout.LayoutParams(width ?: MATCH, height ?: WRAP, Gravity.BOTTOM)
            "top-left" -> FrameLayout.LayoutParams(width ?: WRAP, height ?: WRAP, Gravity.TOP or Gravity.START)
            "top-right" -> FrameLayout.LayoutParams(width ?: WRAP, height ?: WRAP, Gravity.TOP or Gravity.END)
            else -> FrameLayout.LayoutParams(width ?: WRAP, height ?: WRAP, Gravity.CENTER)
        }
        // The system bars: the root pads itself by them, so the panels keep clear of them too
        val corner = overlayEdge[id] == "top-left" || overlayEdge[id] == "top-right"
        lp.setMargins(
            root.paddingLeft + if (overlayEdge[id] == "top-left") x else 0,
            root.paddingTop + if (corner) y else 0,
            root.paddingRight + if (overlayEdge[id] == "top-right") x else 0,
            root.paddingBottom
        )
        panel.layoutParams = lp
    }

    private fun relayoutParent(view: View) {
        (view.parent as? BoxLayout)?.let { layoutChildren(it) }
    }

    private fun setAttribute(id: Int, name: String, value: AttrValue) {
        val view = views[id] ?: return
        if (id in overlayIds) {
            when (name) {
                "edge" -> return run { overlayEdge[id] = value.string ?: "center"; placeOverlay(id) }
                "x" -> return run { overlayX[id] = value.number ?: 0.0; placeOverlay(id) }
                "y" -> return run { overlayY[id] = value.number ?: 0.0; placeOverlay(id) }
                "scrim" -> return run {
                    val color = value.string
                    scrims[id]?.setBackgroundColor(if (color == "none") android.graphics.Color.TRANSPARENT else color?.let { context.resolveColor(it) } ?: ScrimView.DEFAULT)
                }
                "width", "height" -> {
                    val map = if (name == "width") widths else heights
                    val n = value.number
                    if (n == null) map.remove(id) else map[id] = dp(n)
                    return placeOverlay(id)
                }
            }
        }
        when (name) {
            "grow" -> {
                if (value.isOn) grows.add(id) else grows.remove(id)
                return relayoutParent(view)
            }
            "width", "height" -> {
                val map = if (name == "width") widths else heights
                val n = value.number
                if (n == null) map.remove(id) else map[id] = dp(n)
                return relayoutParent(view)
            }
            "maxwidth" -> {
                val n = value.number
                if (n == null) maxWidths.remove(id) else maxWidths[id] = dp(n)
                return relayoutParent(view)
            }
            "background", "hoverBackground", "borderColor", "borderWidth", "radius" -> {
                val paint = paints[id] ?: return
                when (name) {
                    "background" -> paint.background = value.string
                    "hoverBackground" -> paint.hoverBackground = value.string
                    "borderColor" -> paint.borderColor = value.string
                    "borderWidth" -> paint.borderWidth = value.number ?: 0.0
                    "radius" -> paint.radius = value.number ?: 0.0
                }
                paint.paint()
                if (name == "background" && view.parent === root) paintScreen()
                return
            }
            "opacity" -> {
                view.alpha = value.number?.toFloat() ?: 1f
                return
            }
        }

        stack(id)?.let { stack ->
            when (name) {
                "direction" -> {
                    stack.orientation = if (value.string == "row") LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
                    (view as? ScrollBox)?.setHorizontal(value.string == "row")
                    layoutChildren(stack)
                }
                "gap" -> stack.gap = dp(value.number ?: 0.0)
                "stick" -> (view as? ScrollBox)?.stickToEnd = value.string == "end"
                "padding" -> {
                    val (top, right, bottom, left) = (value.sides ?: listOf(0.0, 0.0, 0.0, 0.0)).map { dp(it) }
                    stack.setPadding(left, top, right, bottom)
                }
                "justify" -> stack.justify = value.string
                "clickable" -> {
                    // A box with an `onclick`: a tap that reaches it (a button or field inside takes its own).
                    stack.setOnClickListener(if (value.isOn) View.OnClickListener { onEvent?.invoke(id, "click", emptyMap()) } else null)
                    stack.isClickable = value.isOn
                }
                "sortable" ->
                    if (value.isOn) {
                        if (stack.sortable == null) stack.sortable = Sortable(stack).also { s ->
                            s.onReorder = { from, to -> onEvent?.invoke(id, "reorder", mapOf("from" to from, "to" to to)) }
                        }
                    } else stack.sortable = null
                "align" -> {
                    stack.align = value.string
                    layoutChildren(stack)
                }
            }
            return
        }

        when (view) {
            is NodeSlider -> when (name) {
                "value" -> view.setFromJS(value = value.number ?: 0.0)
                "min" -> view.setFromJS(min = value.number ?: 0.0)
                "max" -> view.setFromJS(max = value.number ?: 100.0)
                "step" -> view.setFromJS(step = value.number ?: 0.0)
                "disabled" -> view.isEnabled = !value.isOn
            }
            is NodeWebView -> view.setAttribute(name, value.string)
            is NodeSelect -> when (name) {
                "options" -> view.setOptions(parseOptions(value.string))
                "value" -> view.setValue(value.string)
                "disabled" -> view.isEnabled = !value.isOn
            }
            is NodeSwitch -> when (name) {
                "checked" -> view.setFromJS(value.isOn)
                "disabled" -> view.isEnabled = !value.isOn
            }
            is ImageBox -> when (name) {
                "src" -> loadImage(id, view, value.string)
                "tint" -> { view.tint = value.string; view.applyTint() }
                "fit" -> view.scaleType = when (value.string) {
                    "cover" -> ImageView.ScaleType.CENTER_CROP
                    "fill" -> ImageView.ScaleType.FIT_XY
                    else -> ImageView.ScaleType.FIT_CENTER
                }
                "alt" -> view.contentDescription = value.string
            }
            is NodeField -> when (name) {
                "value" -> {
                    val text = value.string ?: ""
                    if (view.text.toString() != text) view.setFromJS(text) // don't move the caret needlessly
                }
                "placeholder" -> view.hint = value.string
                "rows" -> { val rows = (value.number ?: 3.0).toInt().coerceAtLeast(1); view.minLines = rows; view.maxLines = rows }
                "disabled" -> view.isEnabled = !value.isOn
                "type" -> {
                    view.setKind(value.string ?: "text")
                    if (paints[id]?.styled == true) paints[id]?.apply() // the kind resets the font
                }
                else -> setTextStyle(id, name, value)
            }
            is Button -> if (name == "disabled") view.isEnabled = !value.isOn else setTextStyle(id, name, value)
            is TextView -> if (name == "lines") {
                val lines = value.number?.toInt() ?: 0
                view.maxLines = if (lines > 0) lines else Int.MAX_VALUE
                view.ellipsize = if (lines > 0) android.text.TextUtils.TruncateAt.END else null
            } else setTextStyle(id, name, value)
        }
    }

    private fun setTextStyle(id: Int, name: String, value: AttrValue) {
        val paint = paints[id] ?: return
        when (name) {
            "bezel" -> paint.styled = value.string != null && !value.isOn
            "padding" -> paint.padding = value.sides ?: if (paint.padding == null) null else listOf(0.0, 0.0, 0.0, 0.0)
            "color" -> paint.color = value.string
            "placeholderColor" -> paint.placeholderColor = value.string
            "size" -> paint.size = value.number?.toFloat()
            "textAlign" -> paint.textAlign = value.string
            "weight" -> paint.weight = when (value.string) {
                null -> null
                "medium" -> 500
                "semibold" -> 600
                "bold" -> 700
                else -> 400
            }
            else -> return
        }
        paint.apply()
    }

    /** Loads `src`, then fires `load` (natural size in pixels) or `error`. Stale loads are dropped. */
    private fun loadImage(id: Int, box: ImageBox, src: String?) {
        box.src = src
        box.setImageDrawable(null)
        if (src.isNullOrEmpty()) {
            box.state = "empty"
            return
        }
        box.state = "loading"
        ImageLoader.load(src) { bitmap ->
            if (box.src != src || views[id] !== box) return@load
            if (bitmap != null) {
                box.setImageBitmap(bitmap)
                box.state = "loaded ${bitmap.width}×${bitmap.height}"
                onEvent?.invoke(id, "load", mapOf("naturalWidth" to bitmap.width, "naturalHeight" to bitmap.height))
            } else {
                box.state = "failed"
                onEvent?.invoke(id, "error", emptyMap())
            }
        }
    }

    // MARK: debug

    /** The view tree as indented text, `<kind> [x,y w×h] ...` per line in dp (used by the self-test). */
    fun describe(): String = StringBuilder().also { out ->
        describe(root, 0, out)
        // Then each open `overlay`: they sit on the frame above the root, not under it.
        for (id in overlayIds.sorted()) views[id]?.let { describe(it, 0, out) }
    }.toString()

    private fun describe(view: View, depth: Int, out: StringBuilder) {
        val kind = ids[view]?.let { kinds[it] } ?: "?"
        out.append("  ".repeat(depth))
            .append("<$kind> [${toDp(view.left)},${toDp(view.top)} ${toDp(view.width)}×${toDp(view.height)}]")
        when (view) {
            is NodeSlider -> out.append(" value ${formatSliderValue(view.value)}")
            is NodeSelect -> out.append(" \"${view.selected ?: ""}\"")
            is NodeSwitch -> out.append(if (view.isChecked) " checked" else " unchecked")
            is ImageBox -> out.append(" ${view.state}")
            is NodeField -> out.append(
                if (view.isPassword) " \"${"•".repeat(view.text.length)}\" password" else " \"${view.text}\""
            )
            is TextView -> out.append(" \"${view.text}\"")
            is ScrollBox -> out.append(" content ${toDp(view.contentLength)} at ${toDp(view.offset)}")
        }
        out.append(ids[view]?.let { paints[it]?.describe() } ?: "")
        out.append('\n')
        val stack = view as? BoxLayout ?: (view as? ScrollBox)?.column ?: return
        for (i in 0 until stack.childCount) describe(stack.getChildAt(i), depth + 1, out)
    }

    /** A JSON array of strings (how the renderer sends a select's `options`). */
    private fun parseOptions(json: String?): List<String> = try {
        val array = org.json.JSONArray(json ?: "[]")
        List(array.length()) { array.get(it).toString() }
    } catch (e: org.json.JSONException) {
        emptyList()
    }

    companion object {
        const val DEFAULT_TEXT_SP = 16f
        private const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
        private const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
    }
}

/** An attribute value from JS (`null`/missing when removed). */
class AttrValue(raw: Any?) {
    private val raw: Any? = if (raw == JSONObject.NULL) null else raw
    val isOn: Boolean get() = raw != null && raw != false
    val number: Double? get() = (raw as? Number)?.toDouble() ?: (raw as? String)?.toDoubleOrNull()
    /** `padding`: one number, or "top right bottom left". */
    val sides: List<Double>?
        get() = number?.let { listOf(it, it, it, it) }
            ?: (raw as? String)?.split(" ")?.mapNotNull { it.toDoubleOrNull() }?.takeIf { it.size == 4 }
    val string: String? get() = raw?.let { if (it is Double && it == Math.floor(it)) it.toLong().toString() else it.toString() }
}

/** `value` for describe(): whole numbers without decimals (same as SvelteNativeCore). */
fun formatSliderValue(value: Double): String =
    if (value == Math.rint(value)) value.toLong().toString() else String.format("%.2f", value)

/** ARGB of `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`. */
fun parseHexColor(value: String): Int? {
    var hex = value.trim()
    if (!hex.startsWith("#")) return null
    hex = hex.substring(1)
    if (hex.length == 3 || hex.length == 4) hex = hex.map { "$it$it" }.joinToString("")
    if (hex.length != 6 && hex.length != 8) return null
    val rgba = hex.toLongOrNull(16) ?: return null
    val v = if (hex.length == 8) rgba else (rgba shl 8) or 0xff
    val a = (v and 0xff).toInt()
    return (a shl 24) or (v shr 8).toInt()
}

/** `box`: a LinearLayout with `gap` (an empty divider between children) and `align`. */
class BoxLayout(context: Context) : LinearLayout(context) {
    var align: String? = null

    /** The column's children with a `maxWidth` (px): [onMeasure] gives them that width, centered, once the column is wider. */
    val maxWidths = HashMap<View, Int>()

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (maxWidths.isNotEmpty() && orientation == VERTICAL && MeasureSpec.getMode(widthMeasureSpec) != MeasureSpec.UNSPECIFIED) {
            val available = MeasureSpec.getSize(widthMeasureSpec) - paddingLeft - paddingRight
            for ((child, max) in maxWidths) {
                val lp = child.layoutParams as? LayoutParams ?: continue
                val capped = available > max
                lp.width = if (capped) max else ViewGroup.LayoutParams.MATCH_PARENT
                lp.gravity = if (capped) Gravity.CENTER_HORIZONTAL else Gravity.NO_GRAVITY
            }
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    /** `sortable`: drag a child to reorder (see Sortable.kt). */
    var sortable: Sortable? = null

    override fun onInterceptTouchEvent(ev: android.view.MotionEvent): Boolean =
        sortable?.intercept(ev) ?: super.onInterceptTouchEvent(ev)

    override fun onTouchEvent(event: android.view.MotionEvent): Boolean =
        sortable?.touch(event) ?: super.onTouchEvent(event)

    var gap = 0
        set(value) {
            field = value
            dividerDrawable = if (value > 0) GapDrawable(value) else null
            showDividers = if (value > 0) SHOW_DIVIDER_MIDDLE else SHOW_DIVIDER_NONE
        }

    /** Where the children go when none of them grows: `start`, `center`, `end` or `between`. */
    var justify: String? = null
        set(value) {
            field = value
            updateGravity()
        }

    override fun setOrientation(orientation: Int) {
        super.setOrientation(orientation)
        updateGravity()
    }

    private fun updateGravity() {
        val row = orientation == HORIZONTAL
        gravity = when (justify) {
            "center" -> if (row) Gravity.CENTER_HORIZONTAL else Gravity.CENTER_VERTICAL
            "end" -> if (row) Gravity.END else Gravity.BOTTOM
            else -> Gravity.START or Gravity.TOP
        }
    }

    /** `between`: the free space goes in the gaps, in equal parts. */
    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        if (justify != "between" || childCount < 2) return
        val row = orientation == HORIZONTAL
        val last = getChildAt(childCount - 1)
        val free = if (row) width - paddingRight - last.right else height - paddingBottom - last.bottom
        if (free <= 0) return
        for (i in 1 until childCount) {
            val shift = free * i / (childCount - 1)
            if (row) getChildAt(i).offsetLeftAndRight(shift) else getChildAt(i).offsetTopAndBottom(shift)
        }
    }

    /** On the root: the configuration changed to the other theme (light or dark). */
    var onThemeChange: (() -> Unit)? = null
    private var wasDark = context.isDark()

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (context.isDark() == wasDark) return
        wasDark = !wasDark
        onThemeChange?.invoke()
    }

    init {
        orientation = VERTICAL
    }

    private class GapDrawable(private val size: Int) : Drawable() {
        override fun getIntrinsicWidth() = size
        override fun getIntrinsicHeight() = size
        override fun draw(canvas: Canvas) {}
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(colorFilter: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSPARENT
    }
}

/**
 * `scroll`: a ScrollView whose content is a column as wide as the scroll view, or with
 * `direction="row"` a HorizontalScrollView whose content is a row as tall as it. The two scrollers
 * are swapped in one FrameLayout, with the same [column] moved between them.
 */
class ScrollBox(context: Context) : FrameLayout(context) {
    val column = BoxLayout(context)
    private val vertical = ScrollView(context)
    private val horizontal = HorizontalScrollView(context)
    private var isHorizontal = false
    /** Is it a horizontal scroll (`direction="row"`)? */
    val isRow get() = isHorizontal

    /** `stick="end"`: start at the end of the content and stay there as it grows, unless the user scrolled away from the end. */
    var stickToEnd = false
        set(value) {
            field = value
            if (value) vertical.post { vertical.scrollTo(0, maxOf(0, column.height - vertical.height)) }
        }

    init {
        setHorizontal(false)
        column.addOnLayoutChangeListener { _, _, top, _, bottom, _, oldTop, _, oldBottom ->
            val length = bottom - top
            val oldLength = oldBottom - oldTop
            if (!stickToEnd || isHorizontal || length == oldLength) return@addOnLayoutChangeListener
            // At the end before the change (or never laid out yet): follow the content.
            if (oldLength == 0 || vertical.scrollY + vertical.height >= oldLength - 1) {
                vertical.post { vertical.scrollTo(0, maxOf(0, column.height - vertical.height)) }
            }
        }
    }

    fun setHorizontal(on: Boolean) {
        isHorizontal = on
        val (old, next) = if (on) vertical to horizontal else horizontal to vertical
        old.removeAllViews()
        removeView(old)
        if (next.parent == null) addView(next, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        next.addView(
            column,
            if (on) LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.MATCH_PARENT)
            else LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
        )
    }

    /** How far the content is scrolled along the scrolling axis, in pixels. */
    val offset get() = if (isHorizontal) horizontal.scrollX else vertical.scrollY

    /** The content's length along the scrolling axis, in pixels. */
    val contentLength get() = if (isHorizontal) column.width else column.height

    fun scrollToEnd() {
        if (isHorizontal) horizontal.scrollTo(column.width - horizontal.width, 0)
        else vertical.scrollTo(0, column.height - vertical.height)
    }
}

/**
 * `slider`: a SeekBar over min…max. SeekBar only has whole-number progress from 0, so with a `step`
 * each unit is one step (values snap to it); without, the range is split in 1000 units.
 */
class NodeSlider(context: Context) : SeekBar(context) {
    private var min = 0.0
    private var maxValue = 100.0
    private var step = 0.0
    private var wanted = 0.0
    private var lastSent: Double? = null
    var onInput: ((Double) -> Unit)? = null
    var onChange: ((Double) -> Unit)? = null

    private val unit get() = if (step > 0) step else (maxValue - min) / 1000
    val value get() = if (unit > 0) min + progress * unit else min

    private val listener = object : OnSeekBarChangeListener {
        override fun onProgressChanged(seekBar: SeekBar, progress: Int, fromUser: Boolean) {
            if (!fromUser) return
            wanted = value
            if (wanted == lastSent) return
            lastSent = wanted
            onInput?.invoke(wanted)
        }
        override fun onStartTrackingTouch(seekBar: SeekBar) {}
        override fun onStopTrackingTouch(seekBar: SeekBar) {
            onChange?.invoke(value)
        }
    }

    init {
        setOnSeekBarChangeListener(listener)
        sync()
    }

    fun setFromJS(value: Double? = null, min: Double? = null, max: Double? = null, step: Double? = null) {
        value?.let { wanted = it }
        min?.let { this.min = it }
        max?.let { this.maxValue = it }
        step?.let { this.step = it }
        sync()
    }

    /** Re-applies the range and the value JS asked for (re-clamped to the range). */
    private fun sync() {
        val units = if (unit > 0) ((maxValue - min) / unit).roundToInt() else 0
        setMax(units)
        progress = toProgress(wanted)
    }

    private fun toProgress(v: Double) =
        if (unit > 0) ((v.coerceIn(min, maxValue) - min) / unit).roundToInt() else 0

    /** What a drag step does: move, then the change listener as from the user (for the self-test). */
    fun dragTo(v: Double) {
        progress = toProgress(v)
        listener.onProgressChanged(this, progress, true)
    }

    /** What lifting the finger does. */
    fun release() = listener.onStopTrackingTouch(this)
}

/** `select`: a Spinner over the options; [onChange] only fires for a pick by the user. */
class NodeSelect(context: Context) : Spinner(context) {
    private var options = emptyList<String>()
    private var wanted: String? = null
    /** The option on show (what JS asked for, or the first). */
    var selected: String? = null
        private set
    var onChange: ((String) -> Unit)? = null

    init {
        onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                val picked = options.getOrNull(position) ?: return
                if (picked == selected) return // the selection sync() made, reported late
                selected = picked
                wanted = picked
                onChange?.invoke(picked)
            }
            override fun onNothingSelected(parent: AdapterView<*>?) {}
        }
    }

    fun setOptions(options: List<String>) {
        this.options = options
        sync()
    }

    fun setValue(value: String?) {
        wanted = value
        sync()
    }

    /** What the user picking `option` in the dropdown does (the listener reports it). */
    fun pick(option: String): Boolean {
        val index = options.indexOf(option)
        if (index < 0) return false
        setSelection(index)
        return true
    }

    private fun sync() {
        val index = options.indexOf(wanted).takeIf { it >= 0 } ?: 0
        selected = options.getOrNull(index)
        adapter = ArrayAdapter(context, android.R.layout.simple_spinner_item, options).also {
            it.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item)
        }
        setSelection(index, false)
    }
}

/** `toggle`: a Switch whose listener ignores changes that came from JS. */
@Suppress("DEPRECATION")
class NodeSwitch(context: Context) : Switch(context) {
    var fromJS = false
        private set

    fun setFromJS(checked: Boolean) {
        if (isChecked == checked) return
        fromJS = true
        isChecked = checked
        fromJS = false
    }
}

/** `input`: an EditText whose text watcher ignores text set from JS. */
class NodeField(context: Context) : EditText(context) {
    var fromJS = false
        private set

    val isPassword get() = inputType and InputType.TYPE_MASK_VARIATION == InputType.TYPE_TEXT_VARIATION_PASSWORD

    /** `type`: `password` (masked), `email` (email keyboard), anything else is plain text. */
    fun setKind(type: String) {
        inputType = InputType.TYPE_CLASS_TEXT or when (type) {
            "password" -> InputType.TYPE_TEXT_VARIATION_PASSWORD
            "email" -> InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
            else -> 0
        }
        typeface = Typeface.DEFAULT // a password input type switches to monospace
        setSelection(text.length)
    }

    fun setFromJS(value: String) {
        fromJS = true
        setText(value)
        setSelection(value.length)
        fromJS = false
    }
}

/** `img`: an ImageView that remembers its `src` and load state. */
class ImageBox(context: Context) : ImageView(context) {
    var src: String? = null
    /** For describe(): empty, loading, loaded W×H, failed. */
    var state = "empty"
    /** `tint`: the image's opaque pixels are drawn in this color (an icon: white on transparent); resolved in the current theme. */
    var tint: String? = null

    fun applyTint() {
        val color = tint?.let { context.resolveColor(it) }
        if (color != null) setColorFilter(color, android.graphics.PorterDuff.Mode.SRC_IN) else clearColorFilter()
    }

    init {
        scaleType = ScaleType.FIT_CENTER
        adjustViewBounds = false
    }
}

/** Loads `data:`, `http(s)://` and `file://` images off the main thread, cached in memory by `src`. */
object ImageLoader {
    private val cache = HashMap<String, Bitmap>()
    private val executor = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    fun load(src: String, done: (Bitmap?) -> Unit) {
        cache[src]?.let { cached -> main.post { done(cached) }; return }
        executor.execute {
            val bitmap = try {
                val bytes = when {
                    src.startsWith("data:") -> {
                        val comma = src.indexOf(',')
                        val meta = src.substring(5, comma)
                        val body = src.substring(comma + 1)
                        if (meta.endsWith(";base64")) Base64.decode(body, Base64.DEFAULT)
                        else java.net.URLDecoder.decode(body, "UTF-8").toByteArray()
                    }
                    else -> URL(src).openStream().use { it.readBytes() }
                }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            } catch (e: Exception) {
                Log.w("SvelteNative", "image $src: ${e.message}")
                null
            }
            main.post {
                if (bitmap != null) cache[src] = bitmap
                done(bitmap)
            }
        }
    }
}
