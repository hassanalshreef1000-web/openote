package com.example.openote

/**
 * **How far an external pen tablet's point has to be stretched to reach the
 * screen's width, and why that is the only correction left.**
 *
 * Measured on the tablet itself, in another app: the ink lands under the pen,
 * the whole height is reachable, and drawing rightwards the ink stops at about
 * two thirds of the width. So the platform is laying the tablet's own axes over
 * the display's NATURAL (portrait) rectangle - an external digitizer has no
 * display association to tell it otherwise - and in landscape that rectangle is
 * only the left part of the window.
 *
 * Nothing else is wrong, so nothing else is touched. y arrives where it should
 * and is left exactly as it is. The quarter turn an earlier build applied is
 * gone: it turned points the platform had already placed correctly, which is
 * what pushed the ink off the pen and made the bottom of the page unreachable.
 * The one correction is a scale on x, so the pen's own reach covers the window's
 * whole width and the page can fill the screen and still be reachable.
 *
 * **Why one function.** The ink, the hover ring and every gesture read the point
 * this returns, because it is applied before the framework sees the event. An
 * earlier build worked its scale out per event SOURCE, so the hover event and
 * the touch event could normalise by different spans: the ring sat under the pen
 * and the ink landed beside it. One function, one set of inputs, both paths, so
 * they cannot drift apart.
 *
 * It is pure arithmetic with no Android types, so the part that can be wrong
 * quietly is testable on the JVM; [MainActivity] does the MotionEvent plumbing
 * around it.
 */
object PenInputTransform {

    /**
     * **The build-time switch.** False and this build ships with the pen exactly
     * as the platform reports it: ink under the pen, and the right part of the
     * page out of reach. Settings ▸ Pen and touch turns the same thing off at
     * runtime, which is what undoes a bad build without waiting for another one.
     */
    const val ENABLED_AT_BUILD = true

    /**
     * **How much of the window's width the pen reaches, when the display cannot
     * say.**
     *
     * 0.6, and it is arithmetic rather than a guess. His panel is 1200 by 2000 in
     * its own portrait orientation, so in landscape the window is 2000 wide while
     * the mapper scales the pen's whole x travel into the panel's PORTRAIT width:
     * 1200 / 2000 = 0.6 exactly. Drawing rightwards in another app stops the ink
     * at that same point - he called it about two thirds, and measuring the
     * photograph of it gives 0.59.
     *
     * It stays a constant only for the case where the device's own report cannot
     * settle it, which is when it reports its range in its own units rather than
     * in the display's pixels. And it says what being wrong looks like: if the
     * ink lands LEFT of the pen towards the right edge this is too small, and if
     * it lands RIGHT of it, too large - and then it is re-measured, or replaced
     * by a calibration the person runs once.
     */
    const val MEASURED_REACH = 0.6f

    /**
     * Landscape, and only landscape.
     *
     * ROTATION_90 and ROTATION_270 are the two landscape orientations; 0 is the
     * panel's own portrait, which is the orientation he studies in and must not
     * change, and 2 is upside down.
     */
    fun landscape(rotation: Int): Boolean = rotation == 1 || rotation == 3

    /**
     * How much of [windowWidth] the pen can reach, as a fraction of it.
     *
     * Three answers, in order of how much is known:
     *
     * 1. **The device reports a range the window's own width covers.** Then it
     *    reaches the whole width already and nothing is stretched.
     * 2. **The device reports a range as wide as the display's short side.** Then
     *    the platform is mapping its own pixels one for one, and how far it
     *    reaches is arithmetic: that side over the window's width.
     * 3. **Anything else**, which is the usual case: an external digitizer reports
     *    its range in its own units (tens of thousands), and nothing in that
     *    number says which part of it the pen can physically produce. Then the
     *    measured [measured] is the answer, and the pen test prints the reported
     *    range so the next report can settle it.
     *
     * A fraction of 1 means there is nothing to stretch. Anything under 0.4 is not
     * a pen that falls short of the edge, it is a window that is not what this
     * code believes it is (a split screen, a desktop-mode window), and guessing
     * there would move the ink off the pen for no reason, so that case is left
     * alone too.
     */
    fun reachFraction(
        reportedSpanX: Float?,
        reportedSpanY: Float?,
        naturalWidth: Float?,
        windowWidth: Float,
        windowHeight: Float,
        measured: Float = MEASURED_REACH,
    ): Float {
        if (windowWidth <= 0f || windowHeight <= 0f) return 1f
        // **The case that must be refused, not scaled.**
        //
        // If the pen's own x range is narrower than the window while its y range
        // is taller than it, the two numbers describe the panel's PORTRAIT
        // rectangle: the platform laid the tablet over the natural orientation and
        // clamped what fell outside the window. Then the pen's lower part is
        // discarded before any app sees it, the mapping is not a proportional
        // squeeze, and stretching x would distort the ink while leaving the dead
        // part exactly where it was. Scaling is refused and the page stays as it
        // is; that state needs the tablet read directly, not a factor.
        //
        // A device reporting in its own units cannot trigger this: its ranges are
        // tens of thousands, so the x span is never under the window's width.
        if (reportedSpanX != null && reportedSpanY != null &&
            reportedSpanX > 0f && reportedSpanY > 0f &&
            reportedSpanX < windowWidth && reportedSpanY > windowHeight
        ) {
            return 1f
        }
        val span = reportedSpanX
        if (span != null && span > 0f && near(span, windowWidth)) return 1f
        if (span != null && span > 0f && naturalWidth != null && naturalWidth > 0f &&
            near(span, naturalWidth)
        ) {
            // The device works in the display's pixels, so the fraction is
            // arithmetic - unless the arithmetic describes no pen at all, which
            // means this window is not the one the display describes, and then
            // nothing is stretched.
            val f = naturalWidth / windowWidth
            return if (sane(f)) f else 1f
        }
        return if (sane(measured)) measured else 1f
    }

    /** Within a tenth: a device's range against a rectangle, to the nearest pixel. */
    private fun near(a: Float, b: Float): Boolean = kotlin.math.abs(a - b) <= b * 0.1f

    /** A fraction that describes a pen falling short of the edge, and not a mistake. */
    private fun sane(f: Float): Boolean = f >= 0.4f && f <= 0.95f

    /**
     * One x, stretched so [reach] of the window's width becomes all of it.
     *
     * y is deliberately absent: it already fills the height, and moving it would
     * take the ink off the pen in the other axis.
     */
    fun stretchX(x: Float, windowWidth: Float, reach: Float): Float {
        if (windowWidth <= 0f || reach <= 0f || reach >= 0.999f) return x
        return (x / reach).coerceIn(0f, windowWidth)
    }
}
