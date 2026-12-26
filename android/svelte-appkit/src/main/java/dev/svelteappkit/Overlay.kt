package dev.svelteappkit

import android.content.Context
import android.graphics.Color
import android.view.View

/**
 * The veil behind an `overlay` panel: it paints the `scrim` color over the app and takes the tap that closes the
 * overlay (the panel is a sibling above it). Until the app picks a color it is a dark veil.
 */
class ScrimView(context: Context) : View(context) {
    var onTap: (() -> Unit)? = null

    init {
        setBackgroundColor(DEFAULT)
        setOnClickListener { onTap?.invoke() }
    }

    companion object {
        val DEFAULT: Int = Color.argb(102, 0, 0, 0)
    }
}
