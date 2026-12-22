package com.skulgen.app

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// A FragmentActivity, because the phone's own fingerprint prompt (staff clock-in) needs one.
class MainActivity : FlutterFragmentActivity() {
    private var fingerprintReader: FingerprintReaderPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        fingerprintReader = FingerprintReaderPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        fingerprintReader?.dispose()
        fingerprintReader = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Deprecated("Forwarded for the fingerprint reader's Bluetooth permission.")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        fingerprintReader?.onPermissionsResult(requestCode, grantResults)
        @Suppress("DEPRECATION")
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }
}
