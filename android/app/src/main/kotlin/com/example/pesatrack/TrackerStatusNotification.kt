package com.example.pesatrack

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import java.math.BigDecimal
import java.util.Calendar

object TrackerStatusNotification {
    private const val channelId = "daily_tracker_status"
    private const val notificationId = 3901
    const val dailyRefreshAction = "com.example.pesatrack.UPDATE_DAILY_STATUS"

    @Suppress("DEPRECATION")
    fun update(context: Context) {
        if (!ReceiptStore.trackingEnabled(context) ||
            !ReceiptStore.notificationsEnabled(context) ||
            !NotificationManagerCompat.from(context).areNotificationsEnabled() ||
            Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            dismiss(context)
            return
        }

        val now = Calendar.getInstance()
        val start = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val end = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, 23)
            set(Calendar.MINUTE, 59)
            set(Calendar.SECOND, 59)
            set(Calendar.MILLISECOND, 999)
        }.timeInMillis
        val spent = ReceiptStore.dailySpending(context, start, end)
        val received = ReceiptStore.dailyReceived(context, start, end)
        val limit = ReceiptStore.dailyLimit(context)
        fun money(amount: Long) = "KSh ${BigDecimal.valueOf(amount, 2).toPlainString()}"

        val spendingText = if (limit == null) {
            "Spent today: ${money(spent)}"
        } else {
            "Spent today: ${money(spent)} / ${money(limit)} limit"
        }
        val receivedText = "Received today: ${money(received)}"
        val compactText = if (limit == null) {
            "Spent ${money(spent)} · In ${money(received)}"
        } else {
            "Spent ${money(spent)} / ${money(limit)} · In ${money(received)}"
        }
        val openApp = PendingIntent.getActivity(
            context,
            notificationId,
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
            as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId,
                    "Daily M-Pesa summary",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { setShowBadge(false) },
            )
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, channelId)
        } else {
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_tracker)
            .setContentTitle("M-Pesa Tracker · Today")
            .setContentText(compactText)
            .setStyle(
                Notification.InboxStyle()
                    .addLine(spendingText)
                    .addLine(receivedText)
                    .setSummaryText("Your daily M-Pesa activity"),
            )
            .setContentIntent(openApp)
            .addAction(
                Notification.Action.Builder(
                    R.drawable.ic_stat_tracker,
                    "Open app",
                    openApp,
                ).build(),
            )
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .build()
        runCatching { manager.notify(notificationId, notification) }
        scheduleNextRefresh(context)
    }

    fun dismiss(context: Context) {
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager)
            ?.cancel(notificationId)
        val intent = PendingIntent.getBroadcast(
            context,
            notificationId,
            Intent(context, TrackerBootReceiver::class.java).setAction(dailyRefreshAction),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE,
        )
        if (intent != null) {
            (context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager)?.cancel(intent)
            intent.cancel()
        }
    }

    private fun scheduleNextRefresh(context: Context) {
        val nextMidnight = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 5)
            set(Calendar.MILLISECOND, 0)
            add(Calendar.DAY_OF_MONTH, 1)
        }.timeInMillis
        val intent = PendingIntent.getBroadcast(
            context,
            notificationId,
            Intent(context, TrackerBootReceiver::class.java).setAction(dailyRefreshAction),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val alarm = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        if (Build.VERSION.SDK_INT >= 23) {
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, nextMidnight, intent)
        } else {
            alarm.set(AlarmManager.RTC_WAKEUP, nextMidnight, intent)
        }
    }
}
