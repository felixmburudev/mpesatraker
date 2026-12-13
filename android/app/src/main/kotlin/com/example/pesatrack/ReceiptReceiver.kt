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
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (parts.isEmpty()) return
        val receipt = Receipts.parse(parts.joinToString("") { it.messageBody.orEmpty() }, parts.first().timestampMillis) ?: return
        if (!ReceiptStore.isInSyncRange(context, receipt["date"] as Long)) return
        val saved = ReceiptStore.save(context, receipt)
        MainActivity.changed?.invoke()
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
            manager.notify(tag, id, builder.setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(title).setContentText(text).setContentIntent(open).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE).setOnlyAlertOnce(true).build())
        }
        val message = when (saved["kind"]) {
            "Payment" -> if (saved["paidByFuliza"] == true) {
                "Paid by Fuliza: ${money(saved["amount"])}"
            } else "Payment: ${money(saved["amount"])}"
            "Reversal" -> "Reversal: ${money(saved["amount"])} deducted"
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
}
