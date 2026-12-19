package com.example.pesatrack

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Telephony
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

class ReceiptReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        if (!ReceiptStore.trackingEnabled(context)) return
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (parts.isEmpty()) return
        val body = parts.joinToString("") { it.messageBody.orEmpty() }
        val timestamp = parts.first().timestampMillis
        val pending = goAsync()
        executor.execute {
            try {
                process(context.applicationContext, body, timestamp)
            } catch (e: Exception) {
                android.util.Log.e("ReceiptReceiver", "Could not process M-Pesa message", e)
            } finally {
                pending.finish()
            }
        }
    }

    private fun process(context: Context, body: String, timestamp: Long) {
        val receipt = Receipts.parse(body, timestamp) ?: return
        if (!ReceiptStore.isInSyncRange(context, receipt["date"] as Long)) return
        val saved = ReceiptStore.save(context, receipt)
        if (saved["deleted"] == true) return
        android.os.Handler(android.os.Looper.getMainLooper()).post { MainActivity.changed?.invoke() }
        TrackerStatusNotification.update(context)
        if (!ReceiptStore.notificationsEnabled(context)) return
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("receipts", "M-Pesa activity", NotificationManager.IMPORTANCE_DEFAULT))
        }
        fun money(value: Any?) = value?.let {
            "KSh " + java.math.BigDecimal.valueOf(it as Long, 2).toPlainString()
        } ?: "KSh 0.00"
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        fun notify(tag: String, id: Int, title: String, text: String) {
            val builder = if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(context, "receipts")
            } else Notification.Builder(context)
            val party = (saved["party"] as? String)?.trim()
            if (saved["kind"] == "Payment" && !party.isNullOrEmpty() &&
                !ReceiptStore.hasExpenseCategory(context, party)
            ) {
                val labelIntent = Intent(context, CategoryActivity::class.java)
                    .setData(android.net.Uri.parse("pesatrack://category/${saved["code"]}"))
                    .putExtra("party", party)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                val label = PendingIntent.getActivity(
                    context, 0, labelIntent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                builder.addAction(android.R.drawable.ic_menu_edit, "Label category", label)
            }
            manager.notify(tag, id, builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title).setContentText(text).setContentIntent(open).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE).setOnlyAlertOnce(true).build())
        }
        val message = when (saved["kind"]) {
            "Payment" -> if (saved["paidByFuliza"] == true) {
                "Paid by Fuliza: ${money(saved["amount"])}"
            } else if (saved["account"] == "Pochi") {
                "Pochi payment: ${money(saved["amount"])}"
            } else "Payment: ${money(saved["amount"])}"
            "Received" -> if (saved["account"] == "Pochi") {
                "Received in Pochi: ${money(saved["amount"])}"
            } else "Received: ${money(saved["amount"])}"
            "Account transfer" ->
                "${saved["transferDirection"]}: ${money(saved["amount"])}"
            "Fuliza repayment" ->
                "Fuliza repaid: ${money(saved["amount"])}"
            "Reversal" -> if (saved["reversalDirection"] == "credit") {
                "Reversal: ${money(saved["amount"])} credited"
            } else {
                "Reversal: ${money(saved["amount"])} debited"
            }
            "Fuliza" -> if (saved.containsKey("debt")) "Fuliza outstanding: " + money(saved["debt"]) else "Fuliza used: " + money(saved["amount"])
            "Balance update" -> "Balance updated"
            else -> saved["kind"].toString() + ": " + money(saved["amount"])
        }
        notify(receipt["code"].toString(), 1, "M-Pesa activity", message)

        if (saved["kind"] == "Payment" || saved["kind"] == "Fuliza") {
            val date = saved["date"] as Long
            val day = Calendar.getInstance().apply {
                timeInMillis = date
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val start = day.timeInMillis
            day.add(Calendar.DAY_OF_MONTH, 1)
            val end = day.timeInMillis - 1
            val spending = ReceiptStore.dailySpending(context, start, end)
            val dayKey = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date(start))
            if (ReceiptStore.markDailyLimitAlert(context, dayKey, spending)) {
                val limit = ReceiptStore.dailyLimit(context) ?: 0L
                notify(
                    "daily-spending-limit-$dayKey",
                    1,
                    "Daily spending limit reached",
                    "Spent ${money(spending)} of your ${money(limit)} daily limit.",
                )
            }
        }
    }

    companion object {
        private val executor = java.util.concurrent.Executors.newSingleThreadExecutor()
    }
}
