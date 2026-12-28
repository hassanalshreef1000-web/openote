package com.example.openote

/**
 * **Where an external pen tablet's point really is, in the window's coordinates.**
 *
 * Reported: a Veikk tablet over OTG draws and hovers correctly in portrait, and in
 * landscape the ink and the hover ring land somewhere else - a quarter turn out,
 * and the right third of the screen unreachable.
 *
 * The cause is below the app. Android rotates a finger and the built-in S Pen into
 * the landscape frame, but an external digitizer over USB has no display
 * association, so its coordinates keep arriving in the panel's own portrait frame.
 * Android does not clip them either - it rescales the device's range onto that
 * portrait rectangle - which is why the reachable area is portrait-shaped inside a
 * landscape window and the far third of the screen cannot be touched.
 *
 * **Why here and not in the canvas.** A point outside the window never reaches the
 * canvas at all: the framework hit-tests at the position, the position is outside,
 * and the event is dropped. So a correction applied to what the canvas receives
 * can only move the dead region, not remove it. This runs before dispatch, so a
 * pen-down anywhere on the panel arrives as an ordinary in-window event.
 *
 * **Why this object and not the MotionEvent.** It is pure arithmetic with no
 * Android types, so the part that can be wrong quietly - the direction of the turn,
 * and whether a clamped range still stretches to the full width - is testable on
 * the JVM. [PenInput] does the MotionEvent plumbing around it.
 */
object PenInputTransform {

    /**
     * The turn to undo, as Android reports it: 0 for the panel's own orientation,
     * 1 and 3 for the two landscape orientations, 2 for upside down.
     *
     * ROTATION_90 is the DRAWN GRAPHICS turned 90 degrees clockwise - Android says
     * so in as many words, and the direction that has to be undone is the
     * graphics', not the hand's. That is the difference between ink landing under
     * the pen and ink landing mirrored about the screen's centre line, which looks
     * plausible everywhere except the middle.
     */
    fun turnNeeded(rotation: Int): Boolean = rotation == 1 || rotation == 3

    /**
     * Turn one point of the panel into the window.
     *
     * [x] and [y] arrive in the frame the platform delivered them in, which for a
     * device it did not rotate spans [spanX] by [spanY] - in practice the panel's
     * portrait rectangle. Normalising by that span before mapping is what makes a
     * device whose range Android clamped (so the pen never reaches the panel's own
     * edge) still stretch across the full landscape width instead of leaving a
     * dead strip. When the span is the whole portrait rectangle the arithmetic
     * collapses to a plain turn, which is the common case.
     *
     * Returns the point in window coordinates, clamped to the window so a stray
     * sample cannot land outside and be dropped again.
     */
    fun apply(
        rotation: Int,
        x: Float,
        y: Float,
        spanX: Float,
        spanY: Float,
        windowWidth: Float,
        windowHeight: Float,
    ): FloatArray {
        if (!turnNeeded(rotation) || spanX <= 0f || spanY <= 0f ||
            windowWidth <= 0f || windowHeight <= 0f
        ) {
            return floatArrayOf(x, y)
        }
        // 0..1 across the frame the platform used.
        val nx = (x / spanX).coerceIn(0f, 1f)
        val ny = (y / spanY).coerceIn(0f, 1f)
        val out = when (rotation) {
            // Graphics turned clockwise: the panel's top-left corner is the
            // window's top-right, so the panel's y runs leftwards from the right
            // edge and the panel's x runs down from the top.
            1 -> floatArrayOf((1f - ny) * windowWidth, nx * windowHeight)
            // Graphics turned counter-clockwise: the panel's top-left corner is
            // the window's bottom-left.
            3 -> floatArrayOf(ny * windowWidth, (1f - nx) * windowHeight)
            else -> floatArrayOf(x, y)
        }
        out[0] = out[0].coerceIn(0f, windowWidth)
        out[1] = out[1].coerceIn(0f, windowHeight)
        return out
    }

    /**
     * Whether a point is proof that this device's coordinates were NOT turned.
     *
     * A turned coordinate cannot fall outside the window. An unturned one can,
     * whenever the pen is over the part of the panel beyond the window's edge - and
     * in landscape the panel's height is the window's width, so that is most of the
     * tablet. This is the fallback for devices older than API 29, where the
     * platform cannot say whether a device is external.
     */
    fun provesUnturned(x: Float, y: Float, windowWidth: Float, windowHeight: Float): Boolean =
        x < 0f || y < 0f || x > windowWidth || y > windowHeight
}
