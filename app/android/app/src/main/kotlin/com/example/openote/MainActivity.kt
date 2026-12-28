package com.example.openote

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import android.os.Build
import android.view.InputDevice
import android.view.MotionEvent
import io.flutter.plugin.common.MethodChannel

/**
 * The phone's way into a folder the person chooses (Google Drive's, say) through
 * Android's own folder picker: list, read and write by document id, with no
 * Google account or sign-in inside the app. The picker grants access to ONE folder
 * and its contents, once, and the grant is kept.
 *
 * Everything that touches the provider runs off the main thread: a Drive folder
 * answers over the network.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "org.openote/saf"
    private val pickRequest = 4711
    private var pendingPick: MethodChannel.Result? = null

    // "Save a copy": the system's own Save-as screen (which can save to Google
    // Drive as well as to the phone), because the desktop's save dialog does not
    // exist here.
    private val saveRequest = 4712
    private var pendingSave: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null

    // **The pen tablet's x, stretched before anything else sees it.**
    //
    // See [PenInputTransform] for why this happens here rather than in the
    // canvas: the ink, the hover ring and every gesture read the same point
    // because nothing downstream is given the chance to work out a different
    // one. An earlier build did the same thing in this place and still put the
    // ring and the ink in different places, because it read its scale per event
    // source; this one reads it per device and per window.
    //
    // Portrait is left alone entirely, so the orientation he studies in cannot
    // be affected by any of this.
    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        val stretched = penEvent(ev) ?: return super.dispatchTouchEvent(ev)
        try {
            return super.dispatchTouchEvent(stretched)
        } finally {
            stretched.recycle()
        }
    }

    override fun dispatchGenericMotionEvent(ev: MotionEvent): Boolean {
        val stretched = penEvent(ev) ?: return super.dispatchGenericMotionEvent(ev)
        try {
            return super.dispatchGenericMotionEvent(stretched)
        } finally {
            stretched.recycle()
        }
    }

    /**
     * The stretch, on or off.
     *
     * Seeded from the build ([PenInputTransform.ENABLED_AT_BUILD]) and moved by
     * the setting in Settings ▸ Pen and touch, which is the thing that makes a
     * wrong scale undoable without waiting for another build.
     */
    private var penStretch = PenInputTransform.ENABLED_AT_BUILD

    /** Whether this window's pointer icon has been taken away already. */
    private var pointerIconHidden = false

    /** A copy of [ev] with its x stretched, or null when this event needs nothing. */
    private fun penEvent(ev: MotionEvent): MotionEvent? {
        if (!penStretch) return null
        if (ev.pointerCount != 1) return null
        // Pen and pen-like only. A finger's point is already where it should be,
        // and stretching it would break pinch, pan and tap.
        val tool = ev.getToolType(0)
        val penTool = tool == MotionEvent.TOOL_TYPE_STYLUS ||
            tool == MotionEvent.TOOL_TYPE_ERASER
        val penSource =
            (ev.source and InputDevice.SOURCE_STYLUS) == InputDevice.SOURCE_STYLUS ||
                (ev.source and InputDevice.SOURCE_MOUSE) == InputDevice.SOURCE_MOUSE
        if (!penTool && !penSource) return null

        @Suppress("DEPRECATION")
        val rotation = windowManager.defaultDisplay.rotation
        if (!PenInputTransform.landscape(rotation)) return null

        // **An external tablet only.** The built-in S Pen reaches the whole panel
        // already, and stretching it would take its ink off the pen. Before API
        // 29 the platform cannot say whether a device is external, and guessing
        // from the coordinates is what put the ink beside the pen last time, so
        // there it is left alone.
        val device = ev.device ?: return null
        val external = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && device.isExternal
        if (!external) return null
        // **And an ABSOLUTE device only.** A mouse plugged into the same tablet
        // is external too, and stretching its pointer would put the arrow
        // somewhere other than where the pointer is - the same fault, for a
        // device that has a system cursor to disagree with. A digitizer reports
        // a range for its axes; a mouse reports relative movement.
        val axisX = device.getMotionRange(MotionEvent.AXIS_X)
        if (axisX == null || axisX.max - axisX.min <= 1f) return null
        val axisY = device.getMotionRange(MotionEvent.AXIS_Y)

        // The window the events are in. The decor view's size is the window's,
        // and it is what the coordinates are measured against.
        val view = window?.decorView ?: return null
        val w = view.width.toFloat()
        val h = view.height.toFloat()
        // Landscape only, and only when the view has a size.
        if (w <= 0f || h <= 0f || w <= h) return null

        val reach = PenInputTransform.reachFraction(
            reportedSpanX = axisX.max - axisX.min,
            reportedSpanY = axisY?.let { it.max - it.min },
            naturalWidth = naturalWidthPx(),
            windowWidth = w,
            windowHeight = h,
        )
        val x = ev.getX(0)
        val outX = PenInputTransform.stretchX(x, w, reach)
        if (outX == x) return null
        hidePointerIcon(view)

        // **y is copied, not computed.** It arrives where it should be; the
        // stroke's height on the page must not change with the width's.
        //
        // **And the samples inside the event come along.** Android batches a
        // frame's worth of pen samples into one event and Flutter expands them
        // into separate moves, so an event rebuilt from its last sample alone
        // would thin a handwriting stroke to the frame rate. The copy starts at
        // the oldest sample and each later one is added in turn, the newest
        // last, which is the order the batch is kept in.
        val props = Array(1) { MotionEvent.PointerProperties() }
        ev.getPointerProperties(0, props[0])
        val coords = Array(1) { MotionEvent.PointerCoords() }
        ev.getPointerCoords(0, coords[0])
        val history = ev.historySize
        if (history > 0) {
            coords[0].x = PenInputTransform.stretchX(ev.getHistoricalX(0, 0), w, reach)
            coords[0].y = ev.getHistoricalY(0, 0)
            coords[0].pressure = ev.getHistoricalPressure(0, 0)
            coords[0].size = ev.getHistoricalSize(0, 0)
        } else {
            coords[0].x = outX
        }
        val out = MotionEvent.obtain(
            ev.downTime,
            if (history > 0) ev.getHistoricalEventTime(0) else ev.eventTime,
            ev.action, 1, props, coords,
            ev.metaState, ev.buttonState, ev.xPrecision, ev.yPrecision,
            ev.deviceId, ev.edgeFlags, ev.source, ev.flags,
        )
        for (i in 1 until history) {
            out.addBatch(
                ev.getHistoricalEventTime(i),
                PenInputTransform.stretchX(ev.getHistoricalX(0, i), w, reach),
                ev.getHistoricalY(0, i),
                ev.getHistoricalPressure(0, i),
                ev.getHistoricalSize(0, i),
                ev.metaState,
            )
        }
        if (history > 0) {
            out.addBatch(
                ev.eventTime, outX, ev.getY(0), ev.getPressure(0), ev.getSize(0),
                ev.metaState,
            )
        }
        return out
    }

    /**
     * The display's short side, in the same pixels the window's coordinates are
     * in: the width of the rectangle the platform lays an unassociated digitizer
     * over. Null when the display cannot be read, which is what the measured
     * fallback in [PenInputTransform.reachFraction] is for.
     */
    @Suppress("DEPRECATION")
    private fun naturalWidthPx(): Float? {
        val dm = android.util.DisplayMetrics()
        windowManager.defaultDisplay.getRealMetrics(dm)
        val a = dm.widthPixels.toFloat()
        val b = dm.heightPixels.toFloat()
        return if (a > 0f && b > 0f) minOf(a, b) else null
    }

    /**
     * The x range the first external pen device reports, in its own units, or null
     * when there is none to ask. This is what the readout prints and what
     * [PenInputTransform.reachFraction] reads when the number happens to be in
     * pixels.
     */
    private fun penDeviceAxisX(): FloatArray? {
        val im = getSystemService(INPUT_SERVICE) as android.hardware.input.InputManager
        for (id in im.inputDeviceIds) {
            val d = im.getInputDevice(id) ?: continue
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && !d.isExternal) continue
            val pen = (d.sources and android.view.InputDevice.SOURCE_STYLUS) != 0 ||
                (d.sources and android.view.InputDevice.SOURCE_MOUSE) != 0
            if (!pen) continue
            val rx = d.getMotionRange(MotionEvent.AXIS_X) ?: continue
            if (rx.max - rx.min <= 1f) continue
            val ry = d.getMotionRange(MotionEvent.AXIS_Y)
            return floatArrayOf(rx.max - rx.min, ry?.let { it.max - it.min } ?: 0f)
        }
        return null
    }

    /**
     * **One pointer on the screen, not two.**
     *
     * Samsung draws no system cursor for an external tablet over OTG, so the app
     * draws the ring itself (see the canvas). A device that DOES draw one would
     * draw it at the untouched point, a visible second pointer that is not where
     * the ink lands - the complaint that sank the previous build. Taking the
     * system icon away leaves the app's ring as the only pointer.
     */
    private fun hidePointerIcon(view: android.view.View) {
        if (pointerIconHidden) return
        pointerIconHidden = true
        view.pointerIcon =
            android.view.PointerIcon.getSystemIcon(this, android.view.PointerIcon.TYPE_NULL)
    }

    /** Put the system pointer icon back, for when the stretch is turned off. */
    private fun restorePointerIcon() {
        if (!pointerIconHidden) return
        pointerIconHidden = false
        window?.decorView?.pointerIcon = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // **Which way the display is turned.**
        //
        // One caller: the canvas, for an external pen tablet whose coordinates
        // Android did not turn. Before Android 14 an absolute digitizer's points
        // arrive in the panel's own axes whatever the display is doing, and
        // compensating means turning them by 90 degrees - and the two landscape
        // orientations need opposite turns. Flutter reports landscape, never
        // which way, so the answer comes from here. A build whose native side
        // does not answer (every other platform) reports nothing and the canvas
        // leaves its coordinates alone.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "openote/display")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "rotation" -> {
                        @Suppress("DEPRECATION")
                        val display = windowManager.defaultDisplay
                        result.success(display.rotation)
                    }
                    // **What the stretch is doing, in numbers.**
                    //
                    // The pen-and-touch readout asks for this: the rotation, the
                    // window and the display's short side are what the fraction
                    // is computed from, and the scale is the one number to change
                    // if the ink ever lands beside the pen again. Read-only, and
                    // it names no account and no content.
                    "penReach" -> {
                        @Suppress("DEPRECATION")
                        val rot = windowManager.defaultDisplay.rotation
                        val w = window?.decorView?.width?.toFloat() ?: 0f
                        val h = window?.decorView?.height?.toFloat() ?: 0f
                        val natural = naturalWidthPx()
                        val penAxis = penDeviceAxisX()
                        val reach = PenInputTransform.reachFraction(
                            reportedSpanX = penAxis?.get(0),
                            reportedSpanY = penAxis?.get(1),
                            naturalWidth = natural,
                            windowWidth = w,
                            windowHeight = h,
                        )
                        result.success(
                            mapOf<String, Any?>(
                                "enabled" to penStretch,
                                "rotation" to rot,
                                "windowWidth" to w,
                                "windowHeight" to h,
                                "naturalWidth" to natural,
                                "penSpanX" to penAxis?.get(0),
                                "penSpanY" to penAxis?.get(1),
                                "reach" to reach,
                                "stretch" to (if (reach > 0f) 1f / reach else 1f),
                            )
                        )
                    }
                    // **The switch behind Settings ▸ Pen and touch.**
                    "setPenStretch" -> {
                        penStretch = call.argument<Boolean>("enabled") ?: true
                        if (!penStretch) restorePointerIcon()
                        result.success(penStretch)
                    }
                    // **What the pen device says about itself.**
                    //
                    // An external tablet reports its own axes; the pen test
                    // prints them so a report can confirm or contradict what the
                    // stretch assumed. Read-only, and it names no account and no
                    // content.
                    "penDevices" -> {
                        val im = getSystemService(INPUT_SERVICE)
                            as android.hardware.input.InputManager
                        val out = ArrayList<Map<String, Any?>>()
                        for (id in im.inputDeviceIds) {
                            val d = im.getInputDevice(id) ?: continue
                            val src = d.sources
                            val pen = (src and android.view.InputDevice.SOURCE_STYLUS) != 0 ||
                                (src and android.view.InputDevice.SOURCE_MOUSE) != 0
                            if (!pen) continue
                            val rx = d.getMotionRange(android.view.MotionEvent.AXIS_X, src)
                            val ry = d.getMotionRange(android.view.MotionEvent.AXIS_Y, src)
                            out.add(
                                mapOf(
                                    "name" to d.name,
                                    "external" to d.isExternal,
                                    "vendor" to d.vendorId,
                                    "product" to d.productId,
                                    "sources" to src,
                                    "xMin" to rx?.min?.toDouble(),
                                    "xMax" to rx?.max?.toDouble(),
                                    "xRes" to rx?.resolution?.toDouble(),
                                    "yMin" to ry?.min?.toDouble(),
                                    "yMax" to ry?.max?.toDouble(),
                                    "yRes" to ry?.resolution?.toDouble(),
                                )
                            )
                        }
                        result.success(out)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickTree" -> {
                        pendingPick = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                            )
                        }
                        startActivityForResult(intent, pickRequest)
                    }
                    "saveFile" -> {
                        if (pendingSave != null) {
                            result.error("busy", "a save is already open", null)
                        } else {
                            @Suppress("UNCHECKED_CAST")
                            val a = call.arguments as Map<String, Any?>
                            pendingSave = result
                            pendingSaveBytes = a["bytes"] as ByteArray
                            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = (a["mime"] as String?) ?: "application/octet-stream"
                                putExtra(Intent.EXTRA_TITLE, a["name"] as String)
                            }
                            startActivityForResult(intent, saveRequest)
                        }
                    }
                    "list", "read", "write", "mkdir" -> background(call.method, call.arguments, result)
                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("UNCHECKED_CAST")
    private fun background(method: String, args: Any?, result: MethodChannel.Result) {
        val a = args as Map<String, Any?>
        Thread {
            try {
                val out: Any? = when (method) {
                    "list" -> list(a["tree"] as String, a["doc"] as String?)
                    "read" -> read(a["tree"] as String, a["doc"] as String)
                    "write" -> write(
                        a["tree"] as String,
                        a["parent"] as String?,
                        a["name"] as String,
                        a["bytes"] as ByteArray
                    )
                    "mkdir" -> mkdir(
                        a["tree"] as String,
                        a["parent"] as String?,
                        a["name"] as String
                    )
                    else -> null
                }
                runOnUiThread { result.success(out) }
            } catch (e: Exception) {
                runOnUiThread { result.error("saf", e.toString(), null) }
            }
        }.start()
    }

    private fun treeUri(tree: String): Uri = Uri.parse(tree)

    private fun list(tree: String, doc: String?): List<Map<String, Any?>> {
        val t = treeUri(tree)
        val id = doc ?: DocumentsContract.getTreeDocumentId(t)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(t, id)
        val cols = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(children, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getString(0),
                        "name" to c.getString(1),
                        "dir" to (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR),
                        "size" to (if (c.isNull(3)) -1L else c.getLong(3)),
                        "modified" to (if (c.isNull(4)) -1L else c.getLong(4))
                    )
                )
            }
        }
        return out
    }

    private fun read(tree: String, doc: String): ByteArray {
        val uri = DocumentsContract.buildDocumentUriUsingTree(treeUri(tree), doc)
        contentResolver.openInputStream(uri).use { return it!!.readBytes() }
    }

    /** A folder called [name] in [parent]: the one that is there, or a new one. */
    private fun mkdir(tree: String, parent: String?, name: String): String {
        val t = treeUri(tree)
        val parentId = parent ?: DocumentsContract.getTreeDocumentId(t)
        val existing = list(tree, parentId).firstOrNull { it["name"] == name && it["dir"] == true }
        if (existing != null) return existing["id"] as String
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(t, parentId)
        val uri = DocumentsContract.createDocument(
            contentResolver, parentUri, DocumentsContract.Document.MIME_TYPE_DIR, name
        ) ?: throw IllegalStateException("could not create folder $name")
        return DocumentsContract.getDocumentId(uri)
    }

    /** Create the file, or replace its whole content if it is already there. */
    private fun write(tree: String, parent: String?, name: String, bytes: ByteArray): String {
        val t = treeUri(tree)
        val parentId = parent ?: DocumentsContract.getTreeDocumentId(t)
        val existing = list(tree, parentId).firstOrNull { it["name"] == name && it["dir"] == false }
        val docId: String
        val uri: Uri
        if (existing != null) {
            docId = existing["id"] as String
            uri = DocumentsContract.buildDocumentUriUsingTree(t, docId)
        } else {
            val parentUri = DocumentsContract.buildDocumentUriUsingTree(t, parentId)
            uri = DocumentsContract.createDocument(
                contentResolver, parentUri, "application/octet-stream", name
            ) ?: throw IllegalStateException("could not create $name")
            docId = DocumentsContract.getDocumentId(uri)
        }
        // "wt": write, truncating, so a shorter file does not keep an old tail.
        contentResolver.openOutputStream(uri, "wt").use { it!!.write(bytes) }
        return docId
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == pickRequest) {
            val result = pendingPick
            pendingPick = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                result?.success(uri.toString())
            } else {
                result?.success(null)
            }
            return
        }
        if (requestCode == saveRequest) {
            val result = pendingSave
            val bytes = pendingSaveBytes
            pendingSave = null
            pendingSaveBytes = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null && bytes != null) {
                Thread {
                    try {
                        contentResolver.openOutputStream(uri, "wt").use { it!!.write(bytes) }
                        runOnUiThread { result?.success(uri.toString()) }
                    } catch (e: Exception) {
                        runOnUiThread { result?.error("save", e.toString(), null) }
                    }
                }.start()
            } else {
                result?.success(null)
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
