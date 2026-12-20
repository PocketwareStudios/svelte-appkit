package dev.svelteappkit

import android.content.Context
import android.content.res.Configuration
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewOutlineProvider
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * How one view looks: its background, border, padding and text. The counterpart of the Apple hosts'
 * Paint.swift. Colors are kept as JS sent them (`#…`, `light-dark(#…, #…)`, `secondary`, …) and
 * resolved when applied: [apply] runs again after a switch between the light and dark themes.
 */
class Paint(private val context: Context, private val view: View) {
    var background: String? = null
    /** There's no pointer to hover with: shown while a button is pressed. */
    var hoverBackground: String? = null
    var borderColor: String? = null
    var borderWidth = 0.0
    var radius = 0.0
    var padding: List<Double>? = null
    /** `bezel` false on a button or input: drawn by its style alone, without the system's shape. */
    var styled = false
    var color: String? = null
    var placeholderColor: String? = null
    var size: Float? = null
    var weight: Int? = null
    var textAlign: String? = null

    /** A background of ours is on the view (and not the system's). */
    private var painted = false
    private var wasStyled = false

    private fun px(dp: Double) =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, dp.toFloat(), context.resources.displayMetrics)

    private fun shape(background: String?): Drawable = GradientDrawable().apply {
        setColor(background?.let { context.resolveColor(it) } ?: 0)
        cornerRadius = px(radius) // GradientDrawable clamps it: a large one is a pill
        if (borderWidth > 0) setStroke(px(borderWidth).roundToInt(), border())
    }

    private fun border() = borderColor?.let { context.resolveColor(it) } ?: context.themeColor(android.R.attr.textColorPrimary)

    /** Draws the background, border and corners. */
    fun paint() {
        if (view is ImageBox) {
            view.setBackgroundColor(background?.let { context.resolveColor(it) } ?: 0)
        } else if (styled || background != null || borderWidth > 0) {
            view.background = if (hoverBackground == null) shape(background) else StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_pressed), shape(hoverBackground))
                addState(intArrayOf(), shape(background))
            }
            painted = true
        } else if (painted) {
            view.background = null
            painted = false
        }
        val corner = px(radius)
        view.outlineProvider = if (corner == 0f) ViewOutlineProvider.BACKGROUND else object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) =
                outline.setRoundRect(0, 0, v.width, v.height, min(corner, min(v.width, v.height) / 2f))
        }
        view.clipToOutline = corner > 0
    }

    /** Everything, from scratch. */
    fun apply() {
        if (view is Button || view is EditText) applyControl(view as TextView)
        else {
            paint()
            padding?.let { applyPadding() }
            if (view is TextView) applyText(view, AndroidTree.DEFAULT_TEXT_SP)
        }
    }

    private fun applyControl(view: TextView) {
        if (styled != wasStyled || !styled) restoreSystemLook(view)
        wasStyled = styled
        if (!styled) {
            if (background != null || borderWidth > 0 || radius > 0) paint()
            return
        }
        view.stateListAnimator = null // no shadow
        view.minHeight = 0
        view.minimumHeight = 0
        view.includeFontPadding = false
        if (view is Button) view.maxLines = 1
        paint()
        applyPadding()
        applyText(view, AndroidTree.DEFAULT_TEXT_SP)
        placeholderColor?.let { view.setHintTextColor(context.resolveColor(it) ?: 0) }
    }

    /** What a new control of this kind looks like, in the current theme. */
    private fun restoreSystemLook(view: TextView) {
        val fresh = if (view is Button) newButton(context) else EditText(context)
        view.background = fresh.background
        painted = false
        view.stateListAnimator = fresh.stateListAnimator
        view.setPadding(fresh.paddingLeft, fresh.paddingTop, fresh.paddingRight, fresh.paddingBottom)
        view.minHeight = fresh.minHeight
        view.minimumHeight = fresh.minimumHeight
        view.includeFontPadding = true
        view.setTextColor(fresh.textColors)
        view.setHintTextColor(fresh.hintTextColors)
        view.setTextSize(TypedValue.COMPLEX_UNIT_PX, fresh.textSize)
        view.typeface = if (view is Button) fresh.typeface else Typeface.DEFAULT
        view.gravity = fresh.gravity
    }

    private fun applyPadding() {
        val (top, right, bottom, left) = (padding ?: listOf(0.0, 0.0, 0.0, 0.0)).map { px(it).roundToInt() }
        view.setPadding(left, top, right, bottom)
    }

    private fun applyText(view: TextView, defaultSize: Float) {
        view.setTextColor(color?.let { context.resolveColor(it) } ?: context.themeColor(android.R.attr.textColorPrimary))
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, size ?: defaultSize)
        view.typeface = Typeface.create(Typeface.DEFAULT, weight ?: 400, false)
        val horizontal = when (textAlign) {
            "center" -> Gravity.CENTER_HORIZONTAL
            "end" -> Gravity.END
            else -> if (view is Button) Gravity.CENTER_HORIZONTAL else Gravity.START
        }
        view.gravity = horizontal or if (view is Button || view is EditText) Gravity.CENTER_VERTICAL else Gravity.TOP
    }

    /** For describe(): the colors as drawn now. */
    fun describe(): String = buildString {
        background?.let { append(" background ${hex(context.resolveColor(it) ?: 0)}") }
        if (view.isPressed) hoverBackground?.let { append(" hover ${hex(context.resolveColor(it) ?: 0)}") }
        if (borderWidth > 0) append(" border $borderWidth ${hex(border())}")
    }

    private fun hex(argb: Int): String {
        val alpha = argb ushr 24
        return String.format("#%06x", argb and 0xffffff) + if (alpha < 255) String.format("%02x", alpha) else ""
    }
}

/** The system's button, sized to its title. */
fun newButton(context: Context) = Button(context).apply {
    isAllCaps = false
    minWidth = 0
    minimumWidth = 0
    val side = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, 14f, resources.displayMetrics).roundToInt()
    setPadding(side, paddingTop, side, paddingBottom)
}

fun Context.isDark() =
    resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

/** A color attribute, in the current theme. */
fun Context.resolveColor(value: String): Int? = when (value) {
    "secondary" -> themeColor(android.R.attr.textColorSecondary)
    "accent" -> themeColor(android.R.attr.colorAccent)
    "label" -> themeColor(android.R.attr.textColorPrimary)
    else -> {
        val pair = if (value.startsWith("light-dark(")) value.removePrefix("light-dark(").removeSuffix(")").split(",") else null
        parseHexColor(if (pair?.size == 2) pair[if (isDark()) 1 else 0] else value)
    }
}

fun Context.themeColor(attr: Int): Int {
    val a = obtainStyledAttributes(intArrayOf(attr))
    try {
        return a.getColor(0, 0)
    } finally {
        a.recycle()
    }
}
