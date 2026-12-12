package com.scottyapp.scotty

import android.Manifest
import android.bluetooth.BluetoothManager
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelUuid
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.UUID

/** Experimental connectionless extended advertisements. No GATT pairing or student connections. */
class ScottyBluetooth(private val activity: FlutterActivity, private val channel: MethodChannel) {
    private val service = ParcelUuid(UUID.fromString("adee0500-4db2-4ec5-a259-e24c905c71a5"))
    private val handler = Handler(Looper.getMainLooper())
    private var permissionResult: MethodChannel.Result? = null
    private var scan: ScanCallback? = null
    private var advertising: AdvertisingSet? = null
    private var callback: AdvertisingSetCallback? = null
    private var adResult: MethodChannel.Result? = null
    private var lastScan: ByteArray? = null
    private var lastScanAt = 0L
    private val adapter get() = (activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "permission" -> requestPermission(call.arguments == true, result)
                    "publicKey" -> result.success(Base64.encodeToString(key(call.arguments as String).certificate.publicKey.encoded, Base64.NO_WRAP))
                    "sign" -> {
                        val args = call.arguments as Map<*, *>
                        val signature = Signature.getInstance("SHA256withECDSA")
                        signature.initSign(key(args["account"] as String).privateKey)
                        signature.update(args["message"] as ByteArray)
                        result.success(signature.sign())
                    }
                    "verify" -> {
                        val args = call.arguments as Map<*, *>
                        val publicKey = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(Base64.decode(args["key"] as String, Base64.DEFAULT)))
                        val signature = Signature.getInstance("SHA256withECDSA")
                        signature.initVerify(publicKey)
                        signature.update(args["message"] as ByteArray)
                        result.success(signature.verify(args["signature"] as ByteArray))
                    }
                    "scan" -> { startScan(); result.success(true) }
                    "stopScan" -> { stopScan(); result.success(null) }
                    "broadcast" -> broadcast(call.arguments as ByteArray, result)
                    "stopBroadcast" -> { stopBroadcast(); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("bluetooth", e.message ?: "Bluetooth operation failed", null) }
        }
    }
    private fun key(account: String): KeyStore.PrivateKeyEntry {
        require(Regex("^[0-9a-fA-F-]{36}$").matches(account))
        val alias = "scotty-signing-" + account
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!store.containsAlias(alias)) {
            val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore")
            generator.initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1")).setDigests(KeyProperties.DIGEST_SHA256).build())
            generator.generateKeyPair()
        }
        return store.getEntry(alias, null) as KeyStore.PrivateKeyEntry
    }
    private fun requestPermission(director: Boolean, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 26) { result.error("unsupported", "Extended Bluetooth requires Android 8 or later", null); return }
        val permissions = if (Build.VERSION.SDK_INT >= 31) {
            arrayOf("android.permission.BLUETOOTH_CONNECT", if (director) "android.permission.BLUETOOTH_ADVERTISE" else "android.permission.BLUETOOTH_SCAN")
        } else if (!director) arrayOf(Manifest.permission.ACCESS_FINE_LOCATION) else emptyArray<String>()
        val missing = permissions.filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }.toTypedArray()
        if (missing.isEmpty()) { result.success(true); return }
        if (permissionResult != null) { result.error("busy", "Bluetooth permission request is active", null); return }
        permissionResult = result
        activity.requestPermissions(missing, 705)
    }
    fun permissions(requestCode: Int, grantResults: IntArray) {
        if (requestCode == 705) {
            permissionResult?.success(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
            permissionResult = null
        }
    }
    private fun startScan() {
        require(Build.VERSION.SDK_INT >= 26)
        stopScan()
        val radio = adapter ?: error("No Bluetooth adapter")
        if (!radio.isEnabled) error("Turn on Bluetooth")
        if (!radio.isLeExtendedAdvertisingSupported) error("Extended Bluetooth advertisements are not supported on this device")
        val scanner = radio.bluetoothLeScanner ?: error("Bluetooth scanning unavailable")
        val cb = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                val data = result.scanRecord?.getServiceData(service) ?: return
                if (data.size !in 100..220) return
                val now = System.currentTimeMillis()
                if (lastScan?.contentEquals(data) == true && now - lastScanAt < 1000) return
                lastScan = data.copyOf(); lastScanAt = now
                handler.post { channel.invokeMethod("packet", data) }
            }
            override fun onScanFailed(errorCode: Int) { handler.post { channel.invokeMethod("scanError", errorCode) } }
        }
        val filter = ScanFilter.Builder().setServiceData(service, byteArrayOf()).build()
        val settings = ScanSettings.Builder().setLegacy(false).setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        scanner.startScan(listOf(filter), settings, cb)
        scan = cb
    }
    private fun stopScan() {
        try { scan?.let { adapter?.bluetoothLeScanner?.stopScan(it) } } catch (_: Exception) {}
        scan = null; lastScan = null
    }
    private fun finishAd(ok: Boolean, status: Int) {
        val result = adResult; adResult = null
        if (ok) result?.success(true) else result?.error("advertising", "Bluetooth broadcast status " + status, null)
    }
    private fun broadcast(packet: ByteArray, result: MethodChannel.Result) {
        require(Build.VERSION.SDK_INT >= 26)
        require(packet.size in 100..220)
        val radio = adapter ?: error("No Bluetooth adapter")
        if (!radio.isEnabled || !radio.isLeExtendedAdvertisingSupported) error("Extended Bluetooth broadcasting unavailable")
        if (radio.leMaximumAdvertisingDataLength < packet.size + 20) error("Bluetooth advertising payload is too large for this device")
        val advertiser = radio.bluetoothLeAdvertiser ?: error("Bluetooth advertising unavailable")
        if (adResult != null) { result.error("busy", "Bluetooth update in progress", null); return }
        val data = AdvertiseData.Builder().addServiceData(service, packet).build()
        adResult = result
        try {
            val existing = advertising
            if (existing != null) {
                existing.setAdvertisingData(data)
            } else {
                val cb = object : AdvertisingSetCallback() {
                    override fun onAdvertisingSetStarted(set: AdvertisingSet?, txPower: Int, status: Int) {
                        handler.post {
                            if (callback !== this) return@post
                            advertising = set
                            if (status != ADVERTISE_SUCCESS) callback = null
                            finishAd(status == ADVERTISE_SUCCESS && set != null, status)
                        }
                    }
                    override fun onAdvertisingDataSet(set: AdvertisingSet?, status: Int) {
                        handler.post { if (callback === this) finishAd(status == ADVERTISE_SUCCESS, status) }
                    }
                }
                callback = cb
                val parameters = AdvertisingSetParameters.Builder().setLegacyMode(false).setConnectable(false).setScannable(false)
                    .setInterval(AdvertisingSetParameters.INTERVAL_LOW).setTxPowerLevel(AdvertisingSetParameters.TX_POWER_MEDIUM).build()
                advertiser.startAdvertisingSet(parameters, data, null, null, null, cb)
            }
        } catch (e: Exception) { adResult = null; throw e }
    }
    private fun stopBroadcast() {
        try { callback?.let { adapter?.bluetoothLeAdvertiser?.stopAdvertisingSet(it) } } catch (_: Exception) {}
        advertising = null; callback = null
        adResult?.error("stopped", "Bluetooth broadcasting stopped", null); adResult = null
    }
    fun close() { stopScan(); stopBroadcast() }
}
