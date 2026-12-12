package com.example.pesatrack

import android.Manifest
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.provider.Telephony
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.regex.Pattern

class MainActivity : FlutterActivity() {
    private val channelName = "pesa_track/sms"
    private var pending: MethodChannel.Result? = null
    private val requestCode = 7042

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            if (call.method != "readSms") { result.notImplemented(); return@setMethodCallHandler }
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) != PackageManager.PERMISSION_GRANTED) {
                pending = result
                ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.READ_SMS), requestCode)
            } else readMessages(result)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == this.requestCode) {
            val result = pending ?: return
            pending = null
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) readMessages(result)
            else result.error("SMS_PERMISSION_DENIED", "SMS access was not granted.", null)
        }
    }

    private fun readMessages(result: MethodChannel.Result) {
        try {
            val rows = mutableListOf<Map<String, Any>>()
            val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT) Telephony.Sms.CONTENT_URI else Uri.parse("content://sms")
            val cursor: Cursor? = contentResolver.query(uri, arrayOf("address", "body", "date", "type"), null, null, "date DESC")
            cursor?.use {
                val addressCol = it.getColumnIndex("address")
                val bodyCol = it.getColumnIndex("body")
                val dateCol = it.getColumnIndex("date")
                val typeCol = it.getColumnIndex("type")
                while (it.moveToNext() && rows.size < 300) {
                    val sender = it.getString(addressCol) ?: ""
                    val body = it.getString(bodyCol) ?: ""
                    if (!isFinancialSender(sender, body)) continue
                    val amount = extractAmount(body) ?: continue
                    // M-Pesa transaction alerts themselves arrive in the inbox, even for payments.
                    // Determine cash flow from the alert wording instead of the SMS folder.
                    val outgoing = listOf("sent to", "paid to", "paid for", "buy goods", "withdraw", "debited").any { phrase -> body.contains(phrase, true) }
                    val received = !outgoing
                    rows.add(mapOf("title" to merchantTitle(body, sender), "body" to body.take(160), "date" to it.getLong(dateCol).toString(), "amount" to amount, "incoming" to received))
                }
            }
            result.success(rows)
        } catch (e: Exception) { result.error("SMS_READ_FAILED", e.message, null) }
    }

    private fun isFinancialSender(sender: String, body: String): Boolean {
        val fromName = sender.contains("mpesa", true) || sender.contains("m-pesa", true) || sender.contains("safaricom", true)
        val transactionText = body.contains("confirmed", true) && (body.contains("Ksh", true) || body.contains("KES", true) || body.contains("received", true) || body.contains("paid", true) || body.contains("sent", true))
        return fromName || transactionText
    }

    private fun extractAmount(body: String): Int? {
        val match = Pattern.compile("(?i)(?:Ksh|KES)\\.?\\s*([0-9][0-9,]*(?:\\.[0-9]{1,2})?)").matcher(body)
        if (!match.find()) return null
        return match.group(1)?.replace(",", "")?.substringBefore(".")?.toIntOrNull()
    }

    private fun merchantTitle(body: String, sender: String): String {
        val patterns = listOf(
            Pattern.compile("(?i)sent to ([^,.;]+)"),
            Pattern.compile("(?i)paid to ([^,.;]+)"),
            Pattern.compile("(?i)bought .*? from ([^,.;]+)"),
            Pattern.compile("(?i)received .*? from ([^,.;]+)")
        )
        for (pattern in patterns) {
            val match = pattern.matcher(body)
            if (match.find()) return match.group(1)?.trim() ?: sender
        }
        return if (sender.isBlank() || sender.all { it.isDigit() || it == '+' }) "M-Pesa" else sender
    }
}
