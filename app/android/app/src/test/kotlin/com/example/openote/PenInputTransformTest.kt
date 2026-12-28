package com.example.openote

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The arithmetic that decides where an external pen tablet's point lands.
 *
 * These are the cases that go wrong quietly: a turn applied the wrong way puts the
 * ink mirrored about the screen's centre line, which looks plausible everywhere
 * except the middle; and a device whose range the platform clamped, if it is not
 * stretched, leaves a dead strip at the edge that no amount of turning fixes.
 */
class PenInputTransformTest {

    // A 7-inch tablet in landscape: the panel is 800x1280 in portrait, so the
    // window is 1280x800 and the frame the coordinates arrive in is 800x1280.
    private val windowWidth = 1280f
    private val windowHeight = 800f
    private val spanX = 800f
    private val spanY = 1280f

    private fun assertPoint(what: String, got: FloatArray, x: Float, y: Float) {
        assertEquals("$what x", x, got[0], 0.001f)
        assertEquals("$what y", y, got[1], 0.001f)
    }

    @Test
    fun `portrait is the identity`() {
        // The orientation he studies in. Nothing may move there, whatever the
        // span or the window says.
        for (rotation in intArrayOf(0, 2)) {
            assertPoint(
                "rotation $rotation",
                PenInputTransform.apply(rotation, 123f, 456f, spanX, spanY, 800f, 1280f),
                123f, 456f,
            )
        }
    }

    @Test
    fun `the two landscape orientations turn opposite ways`() {
        // ROTATION_90 is the graphics turned clockwise, so the panel's top-left
        // corner is the window's top-right.
        assertPoint(
            "rotation 1 top-left",
            PenInputTransform.apply(1, 0f, 0f, spanX, spanY, windowWidth, windowHeight),
            windowWidth, 0f,
        )
        // ROTATION_270 is counter-clockwise: the panel's top-left is the window's
        // bottom-left.
        assertPoint(
            "rotation 3 top-left",
            PenInputTransform.apply(3, 0f, 0f, spanX, spanY, windowWidth, windowHeight),
            0f, windowHeight,
        )
        // The opposite corner, to catch a turn that is right at one corner and
        // mirrored everywhere else.
        assertPoint(
            "rotation 1 bottom-right",
            PenInputTransform.apply(1, spanX, spanY, spanX, spanY, windowWidth, windowHeight),
            0f, windowHeight,
        )
    }

    @Test
    fun `the whole panel reaches the whole window`() {
        // The right edge is the reported fault: the pen never got there. Every
        // corner of the panel must land on a corner of the window.
        var maxX = 0f
        var maxY = 0f
        for (px in floatArrayOf(0f, spanX)) {
            for (py in floatArrayOf(0f, spanY)) {
                val q = PenInputTransform.apply(1, px, py, spanX, spanY, windowWidth, windowHeight)
                if (q[0] > maxX) maxX = q[0]
                if (q[1] > maxY) maxY = q[1]
            }
        }
        assertEquals("reach in x", windowWidth, maxX, 0.001f)
        assertEquals("reach in y", windowHeight, maxY, 0.001f)
    }

    @Test
    fun `a clamped range still stretches to the full width`() {
        // The device reports only 0..480 of its 800-wide axis, so the pen cannot
        // reach the panel's own edge. Normalising by the span it does report has
        // to stretch what it reaches across the whole window instead of leaving a
        // dead strip.
        val clampedY = 480f
        assertPoint(
            "clamped y at its minimum",
            PenInputTransform.apply(1, 0f, 0f, spanX, clampedY, windowWidth, windowHeight),
            windowWidth, 0f,
        )
        assertPoint(
            "clamped y at its maximum",
            PenInputTransform.apply(1, 0f, clampedY, spanX, clampedY, windowWidth, windowHeight),
            0f, 0f,
        )
        val clampedX = 480f
        assertPoint(
            "clamped x at its maximum",
            PenInputTransform.apply(1, clampedX, 0f, clampedX, spanY, windowWidth, windowHeight),
            windowWidth, windowHeight,
        )
    }

    @Test
    fun `a point outside the window proves the coordinates were not turned`() {
        assertEquals(true, PenInputTransform.provesUnturned(100f, 1200f, windowWidth, windowHeight))
        assertEquals(false, PenInputTransform.provesUnturned(100f, 300f, windowWidth, windowHeight))
    }
}
