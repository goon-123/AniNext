package com.aninext.tv

import android.app.Activity
import android.graphics.Bitmap
import android.os.Bundle
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter

/** The code to pair with, or "Ready" once a phone knows this TV. */
class MainActivity : Activity() {
    /** Asked for with "Pair another device". */
    private var pairing = false
    private var drawn: String? = null

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.main)
        VlcFonts.prepare(this)
        findViewById<Button>(R.id.go_on).setOnClickListener {
            link.last?.let { PlayerActivity.open(this, link, it.copy(position = link.lastPosition(it.id) ?: it.position)) }
        }
        findViewById<Button>(R.id.pair).setOnClickListener {
            pairing = !pairing
            show()
        }
        findViewById<Button>(R.id.forget).setOnClickListener {
            pairing = false
            link.forgetPhones()
        }
    }

    override fun onStart() {
        super.onStart()
        link.changed = {
            // The phone that was waiting for the code has used it.
            if (link.paired && !wasPaired) pairing = false
            show()
        }
        show()
    }

    override fun onStop() {
        link.changed = null
        super.onStop()
    }

    private var wasPaired = false

    private fun show() {
        wasPaired = link.paired
        val asking = !link.paired || pairing
        val address = link.pairingLink()
        findViewById<TextView>(R.id.heading).setText(if (asking) R.string.pair_title else R.string.ready_title)
        findViewById<TextView>(R.id.text).text = when {
            address == null -> getString(R.string.no_network)
            asking -> getString(R.string.pair_steps)
            else -> getString(R.string.ready_text, link.name)
        }
        findViewById<View>(R.id.code_panel).visibility = if (asking && address != null) View.VISIBLE else View.GONE
        findViewById<TextView>(R.id.code).text = link.spokenCode
        findViewById<TextView>(R.id.device).text = getString(R.string.device, link.name, link.address ?: "–", BuildConfig.VERSION_NAME)
        if (asking && address != null && address != drawn) {
            drawn = address
            findViewById<ImageView>(R.id.qr).setImageBitmap(qr(address))
        }
        val last = link.last
        findViewById<Button>(R.id.go_on).apply {
            visibility = if (last != null && !asking) View.VISIBLE else View.GONE
            text = getString(R.string.go_on, last?.title.orEmpty())
        }
        findViewById<Button>(R.id.pair).apply {
            visibility = if (link.paired) View.VISIBLE else View.GONE
            setText(if (pairing) R.string.done else R.string.pair_another)
        }
        findViewById<View>(R.id.forget).visibility = if (link.paired && pairing) View.VISIBLE else View.GONE
        if (currentFocus == null || currentFocus?.isShown != true) {
            listOf(R.id.go_on, R.id.pair).map { findViewById<View>(it) }.firstOrNull { it.visibility == View.VISIBLE }?.requestFocus()
        }
    }

    private fun qr(text: String): Bitmap {
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 2))
        // Whole squares, so the camera gets sharp edges.
        val scale = maxOf(1, 640 / matrix.width)
        val size = matrix.width * scale
        val pixels = IntArray(size * size) { if (matrix[(it % size) / scale, (it / size) / scale]) 0xFF000000.toInt() else 0xFFFFFFFF.toInt() }
        return Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
    }
}
