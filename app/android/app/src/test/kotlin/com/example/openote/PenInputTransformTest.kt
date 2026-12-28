package com.example.openote

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The arithmetic that decides where an external pen tablet's point lands.
 *
 * These are the cases that go wrong quietly. Portrait must be the identity, or
 * the orientation he studies in changes with a build he asked for landscape only.
 * y must not move, or the ink comes off the pen vertically while x is being
 * fixed. And the scale has to be the one the display's own shape implies, not a
 * number typed in: a scale that is too big puts the ink to the right of the pen,
 * which is exactly the build he rejected.
 */
class PenInputTransformTest {

    // His tablet: a 2000x1200 panel, so in landscape the window is 2000 wide and
    // the rectangle an unassociated digitizer is laid over is 1200 wide.
    private val windowWidth = 2000f
    private val naturalWidth = 1200f

    @Test
    fun `portrait is not touched`() {
        // The orientation he studies in. Nothing may move there, whatever the
        // display says.
        assertFalse(PenInputTransform.landscape(0))
        assertFalse(PenInputTransform.landscape(2))
    }

    @Test
    fun `both landscape orientations are covered`() {
        assertTrue(PenInputTransform.landscape(1))
        assertTrue(PenInputTransform.landscape(3))
    }

    @Test
    fun `the reach comes from the display, not from a typed-in number`() {
        // Two thirds is what he measured, and the panel's own shape says the
        // same thing to within a measurement's accuracy. The computed answer
        // wins, because it is right for any tablet rather than for his.
        assertEquals(0.6f, PenInputTransform.reachFraction(naturalWidth, windowWidth), 0.0001f)
        // A wider window, a narrower panel: the fraction follows the display.
        assertEquals(0.5f, PenInputTransform.reachFraction(1000f, 2000f), 0.0001f)
    }

    @Test
    fun `with nothing to compute it falls back to the measured two thirds`() {
        assertEquals(
            2f / 3f,
            PenInputTransform.reachFraction(null, windowWidth),
            0.0001f,
        )
        assertEquals(
            2f / 3f,
            PenInputTransform.reachFraction(0f, windowWidth),
            0.0001f,
        )
    }

    @Test
    fun `a display that already fills the window leaves the point alone`() {
        // No gap to close: stretching here would move the ink off the pen.
        assertEquals(1f, PenInputTransform.reachFraction(windowWidth, windowWidth), 0.0001f)
        assertEquals(1f, PenInputTransform.reachFraction(1900f, windowWidth), 0.0001f)
        // A window that is not what this code believes it is - split screen, a
        // desktop-mode window - is left alone rather than guessed at.
        assertEquals(1f, PenInputTransform.reachFraction(400f, windowWidth), 0.0001f)
    }

    @Test
    fun `the pen's own reach becomes the whole width`() {
        val reach = PenInputTransform.reachFraction(naturalWidth, windowWidth)
        // The left edge stays at the left edge, and the rightmost point the pen
        // can produce lands on the window's right edge. That is the whole fix:
        // the right of the page stops being unreachable.
        assertEquals(0f, PenInputTransform.stretchX(0f, windowWidth, reach), 0.001f)
        assertEquals(
            windowWidth,
            PenInputTransform.stretchX(naturalWidth, windowWidth, reach),
            0.001f,
        )
        // Halfway along the pen's travel is halfway across the screen.
        assertEquals(
            windowWidth / 2f,
            PenInputTransform.stretchX(naturalWidth / 2f, windowWidth, reach),
            0.001f,
        )
    }

    @Test
    fun `a point beyond the reach stops at the edge instead of leaving the window`() {
        // The platform can deliver a sample past the reach - the pen's own edge
        // is not exactly where the report says. Such a point must land on the
        // edge, never outside the window, where the framework would drop it and
        // the stroke would end early.
        val reach = PenInputTransform.reachFraction(naturalWidth, windowWidth)
        assertEquals(windowWidth, PenInputTransform.stretchX(1500f, windowWidth, reach), 0.001f)
        assertEquals(0f, PenInputTransform.stretchX(-10f, windowWidth, reach), 0.001f)
    }

    @Test
    fun `no reach and no window are the identity`() {
        assertEquals(123f, PenInputTransform.stretchX(123f, windowWidth, 0f), 0.001f)
        assertEquals(123f, PenInputTransform.stretchX(123f, windowWidth, 1f), 0.001f)
        assertEquals(123f, PenInputTransform.stretchX(123f, 0f, 0.6f), 0.001f)
    }

    @Test
    fun `the scale is the inverse of the reach, and nothing else`() {
        // One number for the report and for anybody re-measuring: his tablet
        // needs x multiplied by 1.667 to fill a 2000-wide window from a 1200-wide
        // rectangle.
        val reach = PenInputTransform.reachFraction(naturalWidth, windowWidth)
        assertEquals(1.6667f, 1f / reach, 0.001f)
        assertEquals(1200f * 1.6667f, PenInputTransform.stretchX(1200f, windowWidth, reach), 0.01f)
    }
}
