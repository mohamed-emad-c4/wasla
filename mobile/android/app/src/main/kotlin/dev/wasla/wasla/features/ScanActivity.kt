package dev.wasla.wasla.features

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.TextView
import android.widget.Toast
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import dev.wasla.wasla.ConnectionService
import dev.wasla.wasla.PairingStore
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Google's on-device document scanner (part of Play services) makes the PDF; Wasla sends it. */
class ScanActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(TextView(this).apply { text = "Opening the scanner…"; setPadding(32, 32, 32, 32) })
        if (state != null) return
        if (PairingStore(this).read() == null) return end("Pair Wasla with your Mac first.")
        ConnectionService.start(this)
        val options = GmsDocumentScannerOptions.Builder()
            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_PDF)
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
            .setGalleryImportAllowed(true).build()
        GmsDocumentScanning.getClient(options).getStartScanIntent(this)
            .addOnSuccessListener { startIntentSenderForResult(it, 1, null, 0, 0, 0) }
            .addOnFailureListener { end("The scanner could not start: ${it.message}") }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (resultCode != RESULT_OK) return finish()
        val pdf = GmsDocumentScanningResult.fromActivityResultIntent(data)?.pdf ?: return end("Nothing was scanned.")
        val service = ConnectionService.instance ?: return end("Wasla is not running. Open it and scan again.")
        val name = "Scan " + SimpleDateFormat("yyyy-MM-dd HH.mm.ss", Locale.US).format(Date()) + ".pdf"
        Thread {
            val message = try {
                service.sendFile(name) { contentResolver.openInputStream(pdf.uri) ?: error("No scan") }
                "Scan queued for your Mac."
            } catch (_: Exception) { "Could not send the scan." }
            runOnUiThread { end(message) }
        }.start()
    }

    private fun end(message: String) {
        Toast.makeText(applicationContext, message, Toast.LENGTH_LONG).show()
        finish()
    }
}
