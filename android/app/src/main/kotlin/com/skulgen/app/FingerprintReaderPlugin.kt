package com.skulgen.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import com.fpreader.fpdevice.AsyncBluetoothReader
import com.fpreader.fpdevice.BluetoothReader
import com.fpreader.fpdevice.UsbReader
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * The fingerprint reader SkulGen sells to schools, plugged into this phone or tablet (USB)
 * or paired with it (Bluetooth), driven through the reader maker's kit (libs/fplib-reader-v3.jar).
 *
 * The kit's own USB permission and plug/unplug helpers are never used: they are written for
 * old Android and crash on Android 12 and later. This class asks for USB permission itself.
 *
 * Everything is one finger at a time: a reader does one job at once, so a second request
 * while one is running is refused as busy. Templates (the reader's own description of a finger,
 * a few hundred bytes) cross to Dart as base64; recognising a finger among the school's
 * registered ones happens here, with the kit's matcher, so it works without the internet.
 */
class FingerprintReaderPlugin(private val activity: FragmentActivity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val CHANNEL = "skulgen/fingerprint_reader"
        const val EVENTS = "skulgen/fingerprint_reader/events"
        const val PERMISSION_REQUEST = 4711
        private const val USB_PERMISSION = "com.skulgen.app.USB_FINGERPRINT_PERMISSION"

        /** The readers the kit knows, by USB vendor and product id. */
        private val USB_READERS = setOf(0x0453 to 0x9005, 0x2009 to 0x7638, 0x2109 to 0x7638, 0x0483 to 0x5720)

        /** The kit's "any address" for its USB commands. */
        private const val ANY = -1
        private const val REF_BYTES = 512
        private const val MATCH_BYTES = 256
        private const val POLL_MS = 50L
        private const val CONNECT_TIMEOUT_MS = 20_000L
        private const val BLUETOOTH_TIMEOUT_MS = 60_000L
    }

    private class Stopped(val code: String, message: String) : Exception(message)

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val methods = MethodChannel(messenger, CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENTS)
    private var events: EventChannel.EventSink? = null

    @Volatile private var cancelled = false
    @Volatile private var busy = false

    private var usbReader: UsbReader? = null
    private var usbDevice: UsbDevice? = null
    private var usbWatch: BroadcastReceiver? = null

    private var bluetooth: AsyncBluetoothReader? = null
    private var bluetoothAddress: String? = null
    private var bluetoothName: String = ""
    private var bluetoothConnected = false
    private var bluetoothConnecting = false
    /** The one Bluetooth request waiting for the reader to answer. */
    private var waiting: ((Map<String, Any?>?, Stopped?) -> Unit)? = null
    private var waitingTimeout: Runnable? = null

    private var connected: Map<String, Any?>? = null
    private var permissionsAnswer: ((Boolean) -> Unit)? = null

    /** The school's registered fingers, loaded for recognising: key -> reference template. */
    @Volatile private var keys: List<String> = emptyList()
    @Volatile private var references: List<ByteArray> = emptyList()
    private val matcher: UsbReader by lazy { UsbReader().also { it.InitMatch() } }

    init {
        methods.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    // -- Flutter --------------------------------------------------------------------------------

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { events?.success(event) }
    }

    private fun prompt(which: String) = emit(mapOf("type" to "prompt", "prompt" to which))

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> result.success(
                mapOf(
                    "usb" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_HOST),
                    "bluetooth" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH),
                ),
            )
            "status" -> result.success(connected)
            "connectUsb" -> connectUsb(result)
            "pairedBluetoothReaders" -> pairedBluetooth(result)
            "connectBluetooth" -> connectBluetooth(call.argument<String>("address") ?: "", result)
            "disconnect" -> {
                disconnect()
                result.success(null)
            }
            "enrol" -> enrol(result)
            "capture" -> capture(call.argument<Int>("timeoutSeconds") ?: 30, result)
            "cancel" -> {
                cancel()
                result.success(null)
            }
            "load" -> load(call.argument<List<Map<String, Any?>>>("templates") ?: emptyList(), result)
            "identify" -> identify(call.argument<String>("template") ?: "", result)
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        disconnect()
        methods.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        worker.shutdownNow()
    }

    private fun fail(result: MethodChannel.Result, code: String, message: String) =
        main.post { result.error(code, message, null) }

    private fun succeed(result: MethodChannel.Result, value: Any?) = main.post { result.success(value) }

    private fun startJob(result: MethodChannel.Result): Boolean {
        if (busy) {
            result.error("busy", "The reader is still busy with the last finger. Wait a moment.", null)
            return false
        }
        busy = true
        cancelled = false
        return true
    }

    // -- USB ------------------------------------------------------------------------------------

    private fun usbManager() = activity.getSystemService(Context.USB_SERVICE) as UsbManager

    private fun connectUsb(result: MethodChannel.Result) {
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_HOST)) {
            return result.error("unsupported", "This phone or tablet cannot use a plugged-in reader. Use a Bluetooth reader.", null)
        }
        val manager = usbManager()
        val device = manager.deviceList.values.firstOrNull { (it.vendorId to it.productId) in USB_READERS }
            ?: return result.error(
                "no_reader",
                "No fingerprint reader is plugged in. Plug it in (an OTG adapter may be needed) and try again.",
                null,
            )
        if (manager.hasPermission(device)) return openUsb(device, result)
        askUsbPermission(manager, device) { granted ->
            if (granted) openUsb(device, result)
            else result.error("permission", "The reader was not allowed. Plug it in again and choose Allow.", null)
        }
    }

    private fun askUsbPermission(manager: UsbManager, device: UsbDevice, answer: (Boolean) -> Unit) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != USB_PERMISSION) return
                runCatching { activity.unregisterReceiver(this) }
                answer(intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false))
            }
        }
        ContextCompat.registerReceiver(activity, receiver, IntentFilter(USB_PERMISSION), ContextCompat.RECEIVER_NOT_EXPORTED)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val intent = PendingIntent.getBroadcast(activity, 0, Intent(USB_PERMISSION).setPackage(activity.packageName), flags)
        manager.requestPermission(device, intent)
    }

    private fun openUsb(device: UsbDevice, result: MethodChannel.Result) {
        if (!startJob(result)) return
        disconnectBluetooth()
        worker.execute {
            try {
                val reader = usbReader ?: UsbReader().also {
                    it.InitMatch()
                    it.SetContextHandler(activity, null)
                    usbReader = it
                }
                if (usbDevice != null) runCatching { reader.CloseDevice() }
                if (reader.OpenDevice() != 0) {
                    usbDevice = null
                    throw Stopped("open_failed", "The reader would not start. Unplug it, plug it in again and try again.")
                }
                usbDevice = device
                val serial = runCatching { device.serialNumber }.getOrNull()
                val info = mapOf(
                    "kind" to "usb",
                    "readerId" to readerId(serial, "USB", "${device.vendorId}:${device.productId}"),
                    "name" to (device.productName ?: "USB fingerprint reader"),
                )
                connected = info
                main.post { watchUnplug() }
                succeed(result, info)
            } catch (stopped: Stopped) {
                fail(result, stopped.code, stopped.message ?: "")
            } catch (error: Throwable) {
                fail(result, "failed", "The reader could not be opened: ${error.javaClass.simpleName}.")
            } finally {
                busy = false
            }
        }
    }

    private fun watchUnplug() {
        if (usbWatch != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != UsbManager.ACTION_USB_DEVICE_DETACHED || usbDevice == null) return
                cancel()
                closeUsb()
                emit(mapOf("type" to "disconnected", "message" to "The reader was unplugged."))
            }
        }
        ContextCompat.registerReceiver(
            activity,
            receiver,
            IntentFilter(UsbManager.ACTION_USB_DEVICE_DETACHED),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        usbWatch = receiver
    }

    private fun closeUsb() {
        val reader = usbReader
        if (usbDevice != null && reader != null) worker.execute { runCatching { reader.CloseDevice() } }
        usbDevice = null
        if (connected?.get("kind") == "usb") connected = null
        usbWatch?.let { runCatching { activity.unregisterReceiver(it) } }
        usbWatch = null
    }

    /** Waits until a finger is on the reader ([present]) or off it. */
    private fun waitFinger(reader: UsbReader, present: Boolean, timeoutMs: Long) {
        val started = SystemClock.elapsedRealtime()
        while (true) {
            if (cancelled) throw Stopped("cancelled", "Stopped.")
            if (usbDevice == null) throw Stopped("not_connected", "The reader is not connected.")
            val there = reader.FxGetImage(ANY) == 0
            if (there == present) return
            if (timeoutMs > 0 && SystemClock.elapsedRealtime() - started > timeoutMs) {
                throw Stopped("timeout", if (present) "No finger was placed on the reader." else "Lift the finger off the reader.")
            }
            SystemClock.sleep(POLL_MS)
        }
    }

    private fun takeImage(reader: UsbReader, slot: Int): Boolean {
        val raw = ByteArray(92160)
        val rawSize = IntArray(1)
        return reader.FxUpImage(ANY, raw, rawSize) == 0 && reader.FxGenChar(ANY, slot) == 0
    }

    private fun usbEnrol(reader: UsbReader): ByteArray {
        val limit = 30_000L
        waitFinger(reader, false, limit)
        prompt("place")
        waitFinger(reader, true, limit)
        if (!takeImage(reader, 0x01)) throw Stopped("failed", "The finger could not be read. Press it flat and try again.")
        prompt("lift")
        waitFinger(reader, false, limit)
        prompt("again")
        waitFinger(reader, true, limit)
        if (!takeImage(reader, 0x02) || reader.FPRegModule(ANY) != 0) {
            throw Stopped("failed", "The two presses did not match. Use the same finger and try again.")
        }
        val reference = ByteArray(REF_BYTES)
        val size = IntArray(1)
        if (reader.FPUpChar(ANY, 0x01, reference, size) != 0) throw Stopped("failed", "The reader did not send the fingerprint. Try again.")
        prompt("lift")
        return reference.copyOf(size[0].takeIf { it in 1..REF_BYTES } ?: REF_BYTES)
    }

    private fun usbCapture(reader: UsbReader, timeoutSeconds: Int): ByteArray {
        val limit = timeoutSeconds * 1000L
        waitFinger(reader, false, limit)
        prompt("place")
        waitFinger(reader, true, limit)
        if (!takeImage(reader, 0x01)) throw Stopped("failed", "The finger could not be read. Press it flat and try again.")
        val template = ByteArray(REF_BYTES)
        val size = IntArray(1)
        if (reader.FPUpChar(ANY, 0x01, template, size) != 0) throw Stopped("failed", "The reader did not send the fingerprint. Try again.")
        return template.copyOf(MATCH_BYTES)
    }

    // -- Bluetooth ------------------------------------------------------------------------------

    private fun adapter(): BluetoothAdapter? =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    private fun bluetoothPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
        } else {
            emptyArray()
        }

    private fun withBluetooth(result: MethodChannel.Result, then: (BluetoothAdapter) -> Unit) {
        val adapter = adapter() ?: return result.error("no_bluetooth", "This phone or tablet has no Bluetooth.", null)
        val missing = bluetoothPermissions().filter {
            ContextCompat.checkSelfPermission(activity, it) != PackageManager.PERMISSION_GRANTED
        }
        val go = {
            if (!adapter.isEnabled) {
                result.error("bluetooth_off", "Turn Bluetooth on, then try again.", null)
            } else {
                then(adapter)
            }
        }
        if (missing.isEmpty()) return go()
        permissionsAnswer = { granted ->
            if (granted) go()
            else result.error("permission", "SkulGen needs the Nearby devices permission to use a Bluetooth reader.", null)
        }
        ActivityCompat.requestPermissions(activity, missing.toTypedArray(), PERMISSION_REQUEST)
    }

    fun onPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST) return false
        val answer = permissionsAnswer ?: return true
        permissionsAnswer = null
        answer(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
        return true
    }

    @SuppressLint("MissingPermission") // checked in withBluetooth
    private fun pairedBluetooth(result: MethodChannel.Result) = withBluetooth(result) { adapter ->
        val paired = adapter.bondedDevices.orEmpty().map { mapOf("name" to (it.name ?: it.address), "address" to it.address) }
        result.success(paired.sortedBy { (it["name"] as String).lowercase() })
    }

    @SuppressLint("MissingPermission") // checked in withBluetooth
    private fun connectBluetooth(address: String, result: MethodChannel.Result) = withBluetooth(result) { adapter ->
        if (!BluetoothAdapter.checkBluetoothAddress(address)) {
            return@withBluetooth result.error("connect_failed", "Choose the reader from the paired devices.", null)
        }
        if (!startJob(result)) return@withBluetooth
        closeUsb()
        disconnectBluetooth()
        val device = adapter.getRemoteDevice(address)
        val reader = bluetoothReader()
        bluetoothAddress = address
        bluetoothName = device.name ?: "Bluetooth fingerprint reader"
        bluetoothConnecting = true
        expect(result, CONNECT_TIMEOUT_MS, "The reader did not answer. Switch it on, keep it near, and try again.")
        reader.connect(device)
    }

    private fun bluetoothReader(): AsyncBluetoothReader {
        bluetooth?.let { return it }
        val reader = AsyncBluetoothReader()
        reader.setOnBluetoothStateListener(object : AsyncBluetoothReader.OnBluetoothStateListener {
            override fun onBluetoothStateChange(state: Int) {
                if (state == BluetoothReader.STATE_CONNECTED && bluetoothConnecting) {
                    bluetoothConnecting = false
                    bluetoothConnected = true
                    finishBluetoothConnect()
                }
            }

            override fun onBluetoothStateDevice(name: String?) {
                if (!name.isNullOrBlank()) bluetoothName = name
            }

            override fun onBluetoothStateLost(reason: Int) {
                if (reason == BluetoothReader.MSG_UNABLE && bluetoothConnecting) {
                    bluetoothConnecting = false
                    answer(null, Stopped("connect_failed", "The reader did not answer. Switch it on, keep it near, and try again."))
                    return
                }
                // A connection this class closed itself is already marked closed: nothing to say.
                if (!bluetoothConnected) return
                bluetoothConnected = false
                if (connected?.get("kind") == "bluetooth") connected = null
                answer(null, Stopped("not_connected", "The Bluetooth reader was disconnected."))
                emit(mapOf("type" to "disconnected", "message" to "The Bluetooth reader was disconnected."))
            }
        })
        reader.setOnEnrolTemplateListener(object : AsyncBluetoothReader.OnEnrolTemplateListener {
            override fun onEnrolTemplateSuccess(model: ByteArray?) = answerTemplate(model)
            override fun onEnrolTemplateFail() =
                answer(null, Stopped("failed", "The finger could not be registered. Press the same finger each time and try again."))
        })
        reader.setOnCaptureTemplateListener(object : AsyncBluetoothReader.OnCaptureTemplateListener {
            override fun onCaptureTemplateSuccess(model: ByteArray?) = answerTemplate(model)
            override fun onCaptureTemplateFail() =
                answer(null, Stopped("failed", "The finger could not be read. Press it flat and try again."))
        })
        bluetooth = reader
        return reader
    }

    private fun finishBluetoothConnect() {
        if (!bluetoothConnected || connected?.get("kind") == "bluetooth") return
        // Named by its Bluetooth address, which never changes: the same reader is the same
        // reader on every phone or tablet it is paired with.
        val info = mapOf(
            "kind" to "bluetooth",
            "readerId" to "BT" + (bluetoothAddress ?: "").uppercase().filter { it in 'A'..'Z' || it in '0'..'9' },
            "name" to bluetoothName,
        )
        connected = info
        answer(info, null)
    }

    private fun answerTemplate(model: ByteArray?) {
        if (model == null || model.isEmpty() || model.all { it.toInt() == 0 }) {
            answer(null, Stopped("failed", "The finger could not be read. Try again."))
        } else {
            answer(mapOf("template" to Base64.encodeToString(model, Base64.NO_WRAP)), null)
        }
    }

    /** Waits for the Bluetooth reader to answer [result], or gives up after [timeoutMs]. */
    private fun expect(result: MethodChannel.Result, timeoutMs: Long, timeoutMessage: String) {
        waiting = { value, stopped ->
            busy = false
            if (stopped != null) result.error(stopped.code, stopped.message, null) else result.success(value)
        }
        val timeout = Runnable { answer(null, Stopped("timeout", timeoutMessage)) }
        waitingTimeout = timeout
        main.postDelayed(timeout, timeoutMs)
    }

    private fun answer(value: Map<String, Any?>?, stopped: Stopped?) {
        main.post {
            val pending = waiting ?: return@post
            waiting = null
            waitingTimeout?.let { main.removeCallbacks(it) }
            waitingTimeout = null
            pending(value, stopped)
        }
    }

    private fun disconnectBluetooth() {
        // Marked closed first, so the reader's own "connection lost" that follows is not news.
        bluetoothConnected = false
        bluetoothConnecting = false
        if (connected?.get("kind") == "bluetooth") connected = null
        bluetooth?.let { runCatching { it.stop() } }
    }

    // -- registering and reading fingers ------------------------------------------------------

    private fun enrol(result: MethodChannel.Result) {
        val kind = connected?.get("kind") ?: return result.error("not_connected", "Connect the reader first.", null)
        if (!startJob(result)) return
        if (kind == "bluetooth") {
            prompt("press_until_done")
            expect(result, BLUETOOTH_TIMEOUT_MS, "No finger was placed on the reader.")
            bluetooth?.EnrolTempatelNoImage()
            return
        }
        val reader = usbReader ?: run {
            busy = false
            return result.error("not_connected", "Connect the reader first.", null)
        }
        worker.execute {
            try {
                succeed(result, mapOf("template" to Base64.encodeToString(usbEnrol(reader), Base64.NO_WRAP)))
            } catch (stopped: Stopped) {
                fail(result, stopped.code, stopped.message ?: "")
            } catch (error: Throwable) {
                fail(result, "failed", "The reader stopped: ${error.javaClass.simpleName}.")
            } finally {
                busy = false
            }
        }
    }

    private fun capture(timeoutSeconds: Int, result: MethodChannel.Result) {
        val kind = connected?.get("kind") ?: return result.error("not_connected", "Connect the reader first.", null)
        if (!startJob(result)) return
        if (kind == "bluetooth") {
            prompt("place")
            val limit = if (timeoutSeconds > 0) timeoutSeconds * 1000L else BLUETOOTH_TIMEOUT_MS
            expect(result, limit, "No finger was placed on the reader.")
            bluetooth?.CaptureTemplateNoImage()
            return
        }
        val reader = usbReader ?: run {
            busy = false
            return result.error("not_connected", "Connect the reader first.", null)
        }
        worker.execute {
            try {
                succeed(result, mapOf("template" to Base64.encodeToString(usbCapture(reader, timeoutSeconds), Base64.NO_WRAP)))
            } catch (stopped: Stopped) {
                fail(result, stopped.code, stopped.message ?: "")
            } catch (error: Throwable) {
                fail(result, "failed", "The reader stopped: ${error.javaClass.simpleName}.")
            } finally {
                busy = false
            }
        }
    }

    private fun cancel() {
        cancelled = true
        if (waiting != null) {
            bluetooth?.bluetoothReader?.let { runCatching { it.StopDeviceCmd() } }
            answer(null, Stopped("cancelled", "Stopped."))
        }
    }

    private fun disconnect() {
        cancel()
        closeUsb()
        disconnectBluetooth()
        connected = null
    }

    // -- recognising ----------------------------------------------------------------------------

    private fun load(items: List<Map<String, Any?>>, result: MethodChannel.Result) {
        worker.execute {
            val loadedKeys = ArrayList<String>(items.size)
            val loaded = ArrayList<ByteArray>(items.size)
            for (item in items) {
                val key = item["key"] as? String ?: continue
                val bytes = runCatching { Base64.decode(item["template"] as? String ?: "", Base64.DEFAULT) }.getOrNull()
                if (bytes == null || bytes.isEmpty()) continue
                loadedKeys.add(key)
                loaded.add(bytes)
            }
            keys = loadedKeys
            references = loaded
            succeed(result, loaded.size)
        }
    }

    private fun identify(template: String, result: MethodChannel.Result) {
        val probe = runCatching { Base64.decode(template, Base64.DEFAULT) }.getOrNull()
            ?: return result.error("failed", "The finger could not be read.", null)
        worker.execute {
            try {
                val refs = references
                val names = keys
                val bestByKey = HashMap<String, Int>()
                for (i in refs.indices) {
                    val score = matcher.MatchTemplate(refs[i], probe)
                    if (score > (bestByKey[names[i]] ?: Int.MIN_VALUE)) bestByKey[names[i]] = score
                }
                val ranked = bestByKey.entries.sortedByDescending { it.value }
                val best = ranked.firstOrNull()
                succeed(
                    result,
                    best?.let { mapOf("key" to it.key, "score" to it.value, "runnerUp" to (ranked.getOrNull(1)?.value ?: 0)) },
                )
            } catch (error: Throwable) {
                fail(result, "failed", "The finger could not be compared: ${error.javaClass.simpleName}.")
            }
        }
    }

    // -- ids ------------------------------------------------------------------------------------

    /** The reader's id as SkulGen keeps it: its serial number in capitals, letters and digits.
     *  A reader that reports none is named from what is known about it on this device. */
    private fun readerId(serial: String?, prefix: String, fallback: String): String {
        val tidy = serial.orEmpty().uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }
        if (tidy.length >= 4) return tidy.take(29)
        @SuppressLint("HardwareIds")
        val device = Settings.Secure.getString(activity.contentResolver, Settings.Secure.ANDROID_ID) ?: ""
        val digest = MessageDigest.getInstance("SHA-256").digest("$fallback|$device".toByteArray())
        val hex = digest.joinToString("") { "%02X".format(it) }
        return "$prefix${hex.take(12)}"
    }
}
