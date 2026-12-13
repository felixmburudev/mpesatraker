package com.example.pesatrack

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Telephony
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object { var changed: (() -> Unit)? = null }
    private var pending: MethodChannel.Result? = null
    private val worker = java.util.concurrent.Executors.newSingleThreadExecutor()
    private fun granted(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pesa_track/sms")
        changed = { channel.invokeMethod("changed", null) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(granted(Manifest.permission.READ_SMS))
                "alerts" -> result.success(ReceiptStore.notificationsEnabled(this) && granted(Manifest.permission.RECEIVE_SMS) && androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled() && (Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS)))
                "theme" -> result.success(ReceiptStore.theme(this))
                "dailyLimit" -> result.success(ReceiptStore.dailyLimit(this))
                "setDailyLimit" -> {
                    val limit = call.argument<Number>("limit")?.toLong()
                    if (limit == null || limit < 0L) {
                        result.error("invalid_limit", "Enter a non-negative daily limit.", null)
                    } else {
                        ReceiptStore.setDailyLimit(this, limit)
                        result.success(true)
                    }
                }
                "agreementAccepted" -> result.success(ReceiptStore.agreementAccepted(this))
                "acceptAgreement" -> {
                    ReceiptStore.acceptAgreement(this)
                    result.success(true)
                }
                "syncRange" -> {
                    ReceiptStore.trimToSavedRange(this)
                    ReceiptStore.syncRange(this)?.let { (start, end) ->
                        result.success(mapOf("start" to start, "end" to end))
                    } ?: result.success(null)
                }
                "setSyncRange" -> {
                    val start = call.argument<Number>("start")?.toLong()
                    val end = call.argument<Number>("end")?.toLong()
                    val autoUpdate = call.argument<Boolean>("autoUpdate") ?: false
                    if (start == null || end == null || !ReceiptStore.setSyncRange(this, start, end, autoUpdate)) {
                        result.error("invalid_range", "Choose a valid receipt date range.", null)
                    } else result.success(true)
                }
                "setTheme" -> {
                    val theme = call.argument<String>("theme")
                    if (theme == "light" || theme == "dark") {
                        ReceiptStore.setTheme(this, theme)
                        result.success(true)
                    } else result.error("invalid_theme", "Choose light or dark.", null)
                }
                "setNotifications" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    if (!enabled) {
                        ReceiptStore.setNotificationsEnabled(this, false)
                        result.success(false)
                    } else {
                        val missing = mutableListOf<String>()
                        if (!granted(Manifest.permission.RECEIVE_SMS)) missing.add(Manifest.permission.RECEIVE_SMS)
                        if (Build.VERSION.SDK_INT >= 33 && !granted(Manifest.permission.POST_NOTIFICATIONS)) missing.add(Manifest.permission.POST_NOTIFICATIONS)
                        if (missing.isEmpty()) {
                            ReceiptStore.setNotificationsEnabled(this, true)
                            result.success(true)
                        } else if (pending != null) result.error("busy", "Permission request in progress.", null)
                        else { pending = result; requestPermissions(missing.toTypedArray(), 7043) }
                    }
                }
                "savedReceipts" -> result.success(ReceiptStore.all(this))
                "connect" -> {
                    val permissions = mutableListOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS)
                    if (Build.VERSION.SDK_INT >= 33) permissions.add(Manifest.permission.POST_NOTIFICATIONS)
                    val missing = permissions.filterNot(::granted)
                    if (missing.isEmpty()) { ReceiptStore.setNotificationsEnabled(this, true); result.success(true) }
                    else if (pending != null) result.error("busy","Permission request in progress",null)
                    else { pending = result; requestPermissions(missing.toTypedArray(), 7042) }
                }
                "readSms" -> {
                    val range = ReceiptStore.syncRange(this)
                    if (range == null) {
                        result.error("range_required", "Select a receipt date range first.", null)
                    } else worker.execute {
                        try {
                            ReceiptStore.trimToSavedRange(this)
                            val pageSize = 500
                            var beforeId: Long? = null
                            while (true) {
                                val selection = if (beforeId == null) "body LIKE ?" else "body LIKE ? AND _id < ?"
                                val selectionArgs = if (beforeId == null) arrayOf("%Confirmed.%")
                                else arrayOf("%Confirmed.%", beforeId.toString())
                                var count = 0
                                var lastId: Long? = beforeId
                                contentResolver.query(
                                    Telephony.Sms.Inbox.CONTENT_URI,
                                    arrayOf("_id", "body", "date"),
                                    selection,
                                    selectionArgs,
                                    "_id DESC LIMIT $pageSize",
                                )?.use { cursor ->
                                    while (cursor.moveToNext() && count < pageSize) {
                                        lastId = cursor.getLong(0)
                                        count++
                                        val receipt = Receipts.parse(
                                            cursor.getString(1).orEmpty(), cursor.getLong(2),
                                        ) ?: continue
                                        val transactionDate = receipt["date"] as Long
                                        if (transactionDate in range.first..range.second) {
                                            ReceiptStore.save(this, receipt)
                                        }
                                    }
                                }
                                if (count < pageSize || lastId == beforeId) break
                                beforeId = lastId
                            }
                            runOnUiThread { result.success(ReceiptStore.all(this)) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("read", "Unable to read M-Pesa messages", null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
    private var observing = false
    private val inboxObserver = object : android.database.ContentObserver(android.os.Handler(android.os.Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) { changed?.invoke() }
    }
    override fun onResume() {
        super.onResume()
        if (!observing && granted(Manifest.permission.READ_SMS)) {
            contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, inboxObserver)
            observing = true
        }
    }
    override fun onPause() {
        if (observing) { contentResolver.unregisterContentObserver(inboxObserver); observing = false }
        super.onPause()
    }
    override fun onDestroy() { changed = null; worker.shutdown(); super.onDestroy() }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7042) {
            val success = granted(Manifest.permission.READ_SMS)
            if (success) ReceiptStore.setNotificationsEnabled(this, true)
            pending?.success(success)
            pending = null
        }
        if (requestCode == 7043) {
            val success = granted(Manifest.permission.RECEIVE_SMS) && (Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS))
            ReceiptStore.setNotificationsEnabled(this, success)
            pending?.success(success)
            pending = null
        }
    }
}
