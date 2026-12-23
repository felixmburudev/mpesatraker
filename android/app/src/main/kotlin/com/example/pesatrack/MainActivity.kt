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
    private fun onWorker(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try {
                val value = action()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                runOnUiThread { result.error("storage", "Could not access local transactions.", null) }
            }
        }
    }
    private fun granted(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pesa_track/sms")
        changed = { channel.invokeMethod("changed", null) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(granted(Manifest.permission.READ_SMS))
                "alerts" -> result.success(ReceiptStore.notificationsEnabled(this) && granted(Manifest.permission.RECEIVE_SMS) && androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled() && (Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS)))
                "trackingEnabled" -> result.success(ReceiptStore.trackingEnabled(this))
                "setTrackingEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    ReceiptStore.setTrackingEnabled(this, enabled)
                    updateSmsObserver()
                    if (enabled) TrackerStatusNotification.update(this)
                    else TrackerStatusNotification.dismiss(this)
                    result.success(enabled)
                }
                "theme" -> result.success(ReceiptStore.theme(this))
                "balancesHidden" -> result.success(ReceiptStore.balancesHidden(this))
                "setBalancesHidden" -> {
                    val hidden = call.argument<Boolean>("hidden") == true
                    ReceiptStore.setBalancesHidden(this, hidden)
                    result.success(true)
                }
                "dailyLimit" -> result.success(ReceiptStore.dailyLimit(this))
                "accountBalances" -> result.success(ReceiptStore.accountBalances(this))
                "categoryPromptSettings" -> result.success(ReceiptStore.categoryPromptSettings(this))
                "setCategoryPromptsEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    ReceiptStore.setCategoryPromptsEnabled(this, enabled)
                    result.success(enabled)
                }
                "dailySummaries" -> {
                    val start = call.argument<Number>("start")?.toLong()
                    val end = call.argument<Number>("end")?.toLong()
                    if (start == null || end == null || start > end) {
                        result.error("range", "Invalid summary range.", null)
                    } else onWorker(result) { ReceiptDatabase.get(this).dailySummaries(start, end) }
                }
                "deleteReceipt" -> {
                    val receiptId = call.argument<String>("receiptId")
                        ?: call.argument<String>("code")
                    if (receiptId == null) result.error("missing_receipt", "Transaction receipt is missing.", null)
                    else onWorker(result) {
                        val deleted = ReceiptStore.deleteReceipt(this, receiptId)
                        TrackerStatusNotification.update(this)
                        deleted
                    }
                }
                "restoreReceipt" -> {
                    val receiptId = call.argument<String>("receiptId")
                        ?: call.argument<String>("code")
                    if (receiptId == null) result.error("missing_receipt", "Transaction receipt is missing.", null)
                    else onWorker(result) {
                        val restored = ReceiptStore.restoreReceipt(this, receiptId)
                        TrackerStatusNotification.update(this)
                        restored
                    }
                }
                "expenseCategoryData" -> result.success(ReceiptStore.expenseCategoryData(this))
                "changeExpenseCategory" -> {
                    val old = call.argument<String>("old")
                    val replacement = call.argument<String>("replacement")
                    if (old == null || !ReceiptStore.changeExpenseCategory(this, old, replacement)) {
                        result.error("invalid_category", "Choose a unique name up to 32 characters.", null)
                    } else result.success(true)
                }
                "addExpenseCategory" -> {
                    val name = call.argument<String>("name")
                    val categories = name?.let { ReceiptStore.addExpenseCategory(this, it) }
                    if (categories == null) {
                        result.error("invalid_category", "Enter a category name up to 32 characters.", null)
                    } else result.success(categories)
                }
                "setPartyExpenseCategory" -> {
                    val party = call.argument<String>("party")
                    val category = call.argument<String>("category")
                    if (party == null || category == null ||
                        !ReceiptStore.setPartyExpenseCategory(this, party, category)
                    ) {
                        result.error("invalid_category_assignment", "Choose a saved expense type.", null)
                    } else result.success(true)
                }
                "setDailyLimit" -> {
                    val limit = call.argument<Number>("limit")?.toLong()
                    if (limit == null || limit < 0L) {
                        result.error("invalid_limit", "Enter a non-negative daily limit.", null)
                    } else {
                        ReceiptStore.setDailyLimit(this, limit)
                        TrackerStatusNotification.update(this)
                        result.success(true)
                    }
                }
                "agreementAccepted" -> result.success(ReceiptStore.agreementAccepted(this))
                "acceptAgreement" -> {
                    ReceiptStore.acceptAgreement(this)
                    result.success(true)
                }
                "syncRange" -> {
                    onWorker(result) {
                        ReceiptStore.syncRange(this)?.let { (start, end) ->
                            mapOf("start" to start, "end" to end)
                        }
                    }
                }
                "setSyncRange" -> {
                    val start = call.argument<Number>("start")?.toLong()
                    val end = call.argument<Number>("end")?.toLong()
                    val autoUpdate = call.argument<Boolean>("autoUpdate") ?: false
                    if (start == null || end == null || start > end) {
                        result.error("invalid_range", "Choose a valid receipt date range.", null)
                    } else {
                        onWorker(result) {
                            val saved = ReceiptStore.setSyncRange(this, start, end, autoUpdate)
                            TrackerStatusNotification.update(this)
                            saved
                        }
                    }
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
                        TrackerStatusNotification.dismiss(this)
                        result.success(false)
                    } else {
                        val missing = mutableListOf<String>()
                        if (!granted(Manifest.permission.RECEIVE_SMS)) missing.add(Manifest.permission.RECEIVE_SMS)
                        if (Build.VERSION.SDK_INT >= 33 && !granted(Manifest.permission.POST_NOTIFICATIONS)) missing.add(Manifest.permission.POST_NOTIFICATIONS)
                        if (missing.isEmpty()) {
                            ReceiptStore.setNotificationsEnabled(this, true)
                            TrackerStatusNotification.update(this)
                            result.success(true)
                        } else if (pending != null) result.error("busy", "Permission request in progress.", null)
                        else { pending = result; requestPermissions(missing.toTypedArray(), 7043) }
                    }
                }
                "savedReceipts" -> onWorker(result) { ReceiptStore.all(this) }
                "deletedReceipts" -> onWorker(result) { ReceiptStore.deleted(this) }
                "connect" -> {
                    val permissions = mutableListOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS)
                    if (Build.VERSION.SDK_INT >= 33) permissions.add(Manifest.permission.POST_NOTIFICATIONS)
                    val missing = permissions.filterNot(::granted)
                    if (missing.isEmpty()) {
                        ReceiptStore.setNotificationsEnabled(this, true)
                        TrackerStatusNotification.update(this)
                        result.success(true)
                    }
                    else if (pending != null) result.error("busy","Permission request in progress",null)
                    else { pending = result; requestPermissions(missing.toTypedArray(), 7042) }
                }
                "readSms", "readLatestSms", "resyncSms" -> {
                    if (!ReceiptStore.trackingEnabled(this)) {
                        onWorker(result) { ReceiptStore.all(this) }
                    } else if (ReceiptStore.syncRange(this) == null) {
                        result.error("range_required", "Select a receipt date range first.", null)
                    } else {
                        val fullResync = call.method == "resyncSms"
                        val range = ReceiptStore.syncRange(this)!!
                        worker.execute {
                            try {
                                syncInboxMessages(range.first, range.second, fullResync)
                                TrackerStatusNotification.update(this)
                                val receipts = ReceiptStore.all(this)
                                runOnUiThread { result.success(receipts) }
                            } catch (e: Exception) {
                                runOnUiThread {
                                    result.error("read", "Unable to read M-Pesa messages", null)
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun syncInboxMessages(start: Long, end: Long, fullResync: Boolean) {
        if (!ReceiptStore.trackingEnabled(this)) return
        val inbox = Telephony.Sms.Inbox.CONTENT_URI
        val maxId = contentResolver.query(inbox, arrayOf("_id"), null, null, "_id DESC LIMIT 1")
            ?.use { cursor -> if (cursor.moveToFirst()) cursor.getLong(0) else 0L }
            ?: 0L
        val previousCursor = ReceiptStore.inboxCursor(this)
        val initialSync = previousCursor == null
        val rescanAll = fullResync || initialSync
        if (fullResync && ReceiptStore.trackingEnabled(this)) {
            ReceiptStore.prepareFullResync(this, start, end)
        }

        if (maxId > 0L) {
            val pageSize = 500
            var afterId = if (rescanAll) 0L else previousCursor ?: maxId
            while (afterId < maxId) {
                val selection = "_id > ? AND _id <= ? AND (body LIKE ? OR body LIKE ?)"
                val selectionArgs = arrayOf(
                    afterId.toString(),
                    maxId.toString(),
                    "%Confirmed.%",
                    "%Confirmed,%",
                )
                var count = 0
                var lastId = afterId
                contentResolver.query(
                    inbox,
                    arrayOf("_id", "body", "date"),
                    selection,
                    selectionArgs,
                    "_id ASC LIMIT $pageSize",
                )?.use { cursor ->
                    while (cursor.moveToNext()) {
                        if (!ReceiptStore.trackingEnabled(this)) break
                        val smsId = cursor.getLong(0)
                        lastId = smsId
                        count++
                        val receipt = Receipts.parse(
                            cursor.getString(1).orEmpty(), cursor.getLong(2),
                        ) ?: continue
                        val transactionDate = receipt["date"] as Long
                        if (transactionDate in start..end) ReceiptStore.save(this, receipt)
                    }
                }
                if (count < pageSize || lastId <= afterId) break
                afterId = lastId
            }
        }
        if (ReceiptStore.trackingEnabled(this)) {
            ReceiptStore.saveInboxCursor(this, maxId)
        }
    }

    private var observing = false
    private val inboxObserver = object : android.database.ContentObserver(android.os.Handler(android.os.Looper.getMainLooper())) {
        override fun onChange(selfChange: Boolean) { changed?.invoke() }
    }

    private fun updateSmsObserver() {
        val shouldObserve = ReceiptStore.trackingEnabled(this) &&
            granted(Manifest.permission.READ_SMS)
        if (shouldObserve && !observing) {
            contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, inboxObserver)
            observing = true
        } else if (!shouldObserve && observing) {
            contentResolver.unregisterContentObserver(inboxObserver)
            observing = false
        }
    }

    override fun onResume() {
        super.onResume()
        worker.execute { TrackerStatusNotification.update(applicationContext) }
        updateSmsObserver()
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
            TrackerStatusNotification.update(this)
            pending?.success(success)
            pending = null
        }
        if (requestCode == 7043) {
            val success = granted(Manifest.permission.RECEIVE_SMS) && (Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS))
            ReceiptStore.setNotificationsEnabled(this, success)
            if (success) TrackerStatusNotification.update(this)
            else TrackerStatusNotification.dismiss(this)
            pending?.success(success)
            pending = null
        }
    }
}
