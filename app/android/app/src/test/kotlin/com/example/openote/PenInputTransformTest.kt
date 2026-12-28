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
 * fixed. And the scale has to be the measured one, not a rounded guess: a scale
 * that is too big puts the ink to the right of the pen, which is the build he
 * rejected, and one that is too small leaves the right of the page out of reach,
 * which is the fault this is meant to end.
 */
class PenInputTransformTest {

    // His tablet: a 2000x1200 panel, so in landscape the window is 2000 wide, the
    // display's short side is 1200, and the pen stops at about two thirds.
    private val windowWidth = 2000f
    private val windowHeight = 1200f
    private val naturalWidth = 1200f
    private val deviceUnits = 20000f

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
    fun `a range in the device's own units falls back to the measured reach`() {
        // What his tablet actually reports: tens of thousands, which says nothing
        // about pixels. His panel is 1200 by 2000, so in landscape the mapper
        // scales the pen into 1200 of the window's 2000: 0.6, and that is the
        // answer.
        assertEquals(
            0.6f,
            PenInputTransform.reachFraction(deviceUnits, deviceUnits * 0.625f, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
        // No device to ask at all: the same answer.
        assertEquals(
            0.6f,
            PenInputTransform.reachFraction(null, null, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
    }

    @Test
    fun `a range the window's own width covers needs no stretch`() {
        // The device reaches the whole width already: stretching here would move
        // the ink off the pen for nothing.
        assertEquals(
            1f,
            PenInputTransform.reachFraction(windowWidth, windowHeight, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
        assertEquals(
            1f,
            PenInputTransform.reachFraction(windowWidth * 1.05f, windowHeight, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
    }

    @Test
    fun `a range in the display's pixels is arithmetic, not a constant`() {
        // A device that reports 1200 is reporting in the display's own pixels, and
        // the platform maps those one for one: how far it reaches follows from the
        // panel's shape rather than from anything measured on one tablet.
        assertEquals(
            0.6f,
            PenInputTransform.reachFraction(naturalWidth, windowHeight, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
    }

    @Test
    fun `a window that is not what this code believes is left alone`() {
        // A split screen or a desktop-mode window: the fraction it implies is not
        // a pen falling short of the edge, so it is not guessed at.
        assertEquals(1f, PenInputTransform.reachFraction(400f, 400f, 400f, windowWidth, windowHeight), 0.0001f)
        assertEquals(1f, PenInputTransform.reachFraction(1900f, 1900f, 1900f, windowWidth, windowHeight), 0.0001f)
    }

    @Test
    fun `the pen's own reach becomes the whole width`() {
        val reach = PenInputTransform.reachFraction(deviceUnits, deviceUnits * 0.625f, naturalWidth, windowWidth, windowHeight)
        val reachX = reach * windowWidth
        // The left edge stays at the left edge, and the rightmost point the pen
        // can produce lands on the window's right edge. That is the whole fix:
        // the right of the page stops being unreachable.
        assertEquals(0f, PenInputTransform.stretchX(0f, windowWidth, reach), 0.001f)
        assertEquals(windowWidth, PenInputTransform.stretchX(reachX, windowWidth, reach), 0.001f)
        // Halfway along the pen's travel is halfway across the screen.
        assertEquals(
            windowWidth / 2f,
            PenInputTransform.stretchX(reachX / 2f, windowWidth, reach),
            0.001f,
        )
    }

    @Test
    fun `a point beyond the reach stops at the edge instead of leaving the window`() {
        // The platform can deliver a sample past the reach - the pen's own edge is
        // not exactly where the measurement says. Such a point must land on the
        // edge, never outside the window, where the framework would drop it and the
        // stroke would end early.
        val reach = PenInputTransform.reachFraction(deviceUnits, deviceUnits * 0.625f, naturalWidth, windowWidth, windowHeight)
        assertEquals(windowWidth, PenInputTransform.stretchX(1500f, windowWidth, reach), 0.001f)
        assertEquals(0f, PenInputTransform.stretchX(-10f, windowWidth, reach), 0.001f)
    }

    @Test
    fun `no reach and no window are the identity`() {
        assertEquals(123f, PenInputTransform.stretchX(123f, windowWidth, 0f), 0.001f)
        assertEquals(123f, PenInputTransform.stretchX(123f, windowWidth, 1f), 0.001f)
        assertEquals(123f, PenInputTransform.stretchX(123f, 0f, 2f / 3f), 0.001f)
    }

    @Test
    fun `the scale is the inverse of the reach, and nothing else`() {
        // One number for the report and for anybody re-measuring: 0.6 of a
        // 2000-wide window means x is multiplied by 1.6667, and the pen's reach
        // ends at 1200 - the panel's own portrait width.
        val reach = PenInputTransform.reachFraction(deviceUnits, deviceUnits * 0.625f, naturalWidth, windowWidth, windowHeight)
        assertEquals(1.6667f, 1f / reach, 0.001f)
        assertEquals(1200f, reach * windowWidth, 0.01f)
        // And the scale is applied to x alone: the function has no y to move.
        assertEquals(200f, PenInputTransform.stretchX(120f, windowWidth, reach), 0.5f)
    }

    @Test
    fun `ranges that describe the panel's portrait rectangle are refused`() {
        // The other mechanism: the platform laid the tablet over the natural
        // portrait rectangle and clamped what fell outside the window. The pen's
        // x then spans the panel's width (1200 of a 2000-wide window) while its y
        // spans the panel's height (2000, more than the 1200 the window has), so
        // the lower part of the pad is discarded before any app sees it. Scaling x
        // would stretch the ink and leave that part exactly as dead, so nothing is
        // scaled and the page stays as it is until the tablet is read directly.
        assertEquals(
            1f,
            PenInputTransform.reachFraction(1200f, 2000f, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
        // The proportional squeeze reports the other way round: x spans the
        // panel's width while y spans the window's own height, so nothing is being
        // discarded below the window and the 0.6 is a real shortfall. That one is
        // scaled.
        assertEquals(
            0.6f,
            PenInputTransform.reachFraction(1200f, 1200f, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
        // And a device whose range is as wide as the window needs nothing at all.
        assertEquals(
            1f,
            PenInputTransform.reachFraction(2000f, 1200f, naturalWidth, windowWidth, windowHeight),
            0.0001f,
        )
    }
}
