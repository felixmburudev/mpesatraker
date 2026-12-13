package com.example.pesatrack

import android.content.Context
import org.json.JSONObject
import java.util.Calendar

object ReceiptStore {
    private const val preferencesName = "pesa_track_receipts"
    private const val settingsName = "pesa_track_settings"

    fun save(context: Context, receipt: Map<String, Any>): Map<String, Any> {
        val code = receipt["code"] as String
        val kind = receipt["kind"] as String
        val store = preferences(context)
        val payment = store.getString("$code:Payment", null)?.let(::decode)
        val oldFuliza = store.getString("$code:Fuliza", null)?.let(::decode)
        val previousFuliza = oldFuliza ?: payment?.takeIf { it["paidByFuliza"] == true }
        val stored = when (kind) {
            "Fuliza" -> payment?.let { mergePaymentWithFuliza(it, receipt) } ?: receipt
            "Payment" -> previousFuliza?.let { mergePaymentWithFuliza(receipt, it) } ?: receipt
            else -> receipt
        }
        val transactionKey = "$code:${stored["kind"]}"
        val json = JSONObject()
        stored.forEach { (key, value) -> json.put(key, value) }
        val edit = store.edit()
        if (kind == "Payment" || kind == "Fuliza") {
            edit.remove("$code:Payment").remove("$code:Fuliza")
        }
        edit.putString(transactionKey, json.toString()).apply()
        return stored
    }

    fun all(context: Context): List<Map<String, Any>> {
        val receipts = preferences(context).all.values.mapNotNull { encoded ->
            if (encoded !is String) return@mapNotNull null
            decode(encoded)
        }
        val normalized = mutableListOf<Map<String, Any>>()
        val migration = preferences(context).edit()
        var migrated = false
        for (group in receipts.groupBy { it["code"] }.values) {
            val payment = group.firstOrNull { it["kind"] == "Payment" }
            val fuliza = group.firstOrNull { it["kind"] == "Fuliza" }
            if (payment != null && fuliza != null) {
                val merged = mergePaymentWithFuliza(payment, fuliza)
                normalized.add(merged)
                normalized.addAll(group.filter {
                    it["kind"] != "Payment" && it["kind"] != "Fuliza"
                })
                val code = payment["code"] as String
                val json = JSONObject()
                merged.forEach { (key, value) -> json.put(key, value) }
                migration.remove("$code:Fuliza")
                    .putString("$code:Payment", json.toString())
                migrated = true
            } else {
                normalized.addAll(group)
            }
        }
        if (migrated) migration.apply()
        return normalized.sortedByDescending { it["date"] as Long }
    }

    private fun decode(encoded: String): Map<String, Any>? = try {
        val json = JSONObject(encoded)
        buildMap<String, Any> {
            for (key in listOf("code", "kind", "party")) {
                if (json.has(key)) put(key, json.getString(key))
            }
            for (key in listOf(
                "amount", "fee", "accessFee", "date", "wallet", "debt", "debtDate",
                "fulizaAmount",
            )) {
                if (json.has(key)) put(key, json.getLong(key))
            }
            if (json.has("paidByFuliza")) put("paidByFuliza", json.getBoolean("paidByFuliza"))
        }
    } catch (_: Exception) { null }

    private fun mergePaymentWithFuliza(
        payment: Map<String, Any>,
        fuliza: Map<String, Any>,
    ): Map<String, Any> = buildMap {
        putAll(payment)
        put("kind", "Payment")
        put("paidByFuliza", true)
        val financedAmount = fuliza["fulizaAmount"] ?: fuliza["amount"]
        if (financedAmount != null) put("fulizaAmount", financedAmount)
        fuliza["accessFee"]?.let { put("accessFee", it) }
        fuliza["debt"]?.let {
            put("debt", it)
            (fuliza["debtDate"] ?: fuliza["date"])?.let { timestamp ->
                put("debtDate", timestamp)
            }
        }
        fuliza["wallet"]?.let { put("wallet", it) }
    }

    fun notificationsEnabled(context: Context): Boolean =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getBoolean("notificationsEnabled", true)

    fun setNotificationsEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("notificationsEnabled", enabled).apply()
    }

    fun theme(context: Context): String =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getString("theme", "light") ?: "light"

    fun setTheme(context: Context, theme: String) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putString("theme", theme).apply()
    }

    fun dailyLimit(context: Context): Long? {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        if (!settings.contains("dailyLimit")) return null
        return settings.getLong("dailyLimit", 0L).takeIf { it > 0L }
    }

    fun setDailyLimit(context: Context, limit: Long) {
        val edit = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE).edit()
        if (limit > 0L) edit.putLong("dailyLimit", limit) else edit.remove("dailyLimit")
        edit.remove("dailyLimitAlertDate").apply()
    }

    fun dailySpending(context: Context, start: Long, end: Long): Long =
        all(context).asSequence()
            .filter { (it["date"] as Long) in start..end }
            .sumOf { receipt ->
                val amount = receipt["amount"] as? Long ?: 0L
                val fee = receipt["fee"] as? Long ?: 0L
                val accessFee = receipt["accessFee"] as? Long ?: 0L
                when (receipt["kind"]) {
                    "Payment" -> amount + fee + accessFee
                    "Fuliza" -> amount + accessFee
                    else -> 0L
                }
            }

    @Synchronized
    fun markDailyLimitAlert(context: Context, date: String, spending: Long): Boolean {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val limit = dailyLimit(context) ?: return false
        if (spending < limit || settings.getString("dailyLimitAlertDate", null) == date) {
            return false
        }
        settings.edit().putString("dailyLimitAlertDate", date).apply()
        return true
    }

    fun agreementAccepted(context: Context): Boolean =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getBoolean("agreementAccepted", false)

    fun acceptAgreement(context: Context) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("agreementAccepted", true).apply()
    }

    fun syncRange(context: Context): Pair<Long, Long>? {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        if (!settings.contains("syncStart") || !settings.contains("syncEnd")) return null
        val storedStart = settings.getLong("syncStart", 0L)
        val storedEnd = settings.getLong("syncEnd", 0L)
        if (storedStart > storedEnd) return null

        var autoUpdate = settings.getBoolean("syncRangeAutoUpdate", false)
        if (!settings.contains("syncRangeAutoUpdate")) {
            autoUpdate = looksLikeMonthToDate(context, storedStart, storedEnd)
            settings.edit().putBoolean("syncRangeAutoUpdate", autoUpdate).apply()
        }
        if (!autoUpdate) return storedStart to storedEnd

        val today = Calendar.getInstance()
        today.set(Calendar.HOUR_OF_DAY, 0)
        today.set(Calendar.MINUTE, 0)
        today.set(Calendar.SECOND, 0)
        today.set(Calendar.MILLISECOND, 0)
        val endExclusive = (today.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, 1)
        }.timeInMillis
        val start = (today.clone() as Calendar).apply {
            set(Calendar.DAY_OF_MONTH, 1)
        }.timeInMillis
        val end = endExclusive - 1
        if (start != storedStart || end != storedEnd) {
            settings.edit().putLong("syncStart", start).putLong("syncEnd", end).apply()
            trimToRange(context, start, end)
        }
        return start to end
    }

    private fun looksLikeMonthToDate(context: Context, start: Long, end: Long): Boolean {
        val startDate = Calendar.getInstance().apply { timeInMillis = start }
        val endDate = Calendar.getInstance().apply { timeInMillis = end }
        val today = Calendar.getInstance()
        val startIsFirstOfMonth = startDate.get(Calendar.DAY_OF_MONTH) == 1
        val sameMonth = startDate.get(Calendar.YEAR) == endDate.get(Calendar.YEAR) &&
            startDate.get(Calendar.MONTH) == endDate.get(Calendar.MONTH)
        val endIsBeforeToday = endDate.get(Calendar.YEAR) < today.get(Calendar.YEAR) ||
            endDate.get(Calendar.YEAR) == today.get(Calendar.YEAR) &&
            (endDate.get(Calendar.DAY_OF_YEAR) < today.get(Calendar.DAY_OF_YEAR))
        if (startIsFirstOfMonth && sameMonth && endIsBeforeToday) return true

        val yesterday = (today.clone() as Calendar).apply {
            add(Calendar.DAY_OF_MONTH, -1)
        }
        val endDay = Calendar.getInstance().apply { timeInMillis = end }
        return startIsFirstOfMonth &&
            endDay.get(Calendar.YEAR) == yesterday.get(Calendar.YEAR) &&
            endDay.get(Calendar.DAY_OF_YEAR) == yesterday.get(Calendar.DAY_OF_YEAR)
    }

    fun setSyncRange(
        context: Context,
        start: Long,
        end: Long,
        autoUpdate: Boolean = false,
    ): Boolean {
        if (start > end) return false
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit()
            .putLong("syncStart", start)
            .putLong("syncEnd", end)
            .putBoolean("syncRangeAutoUpdate", autoUpdate)
            .apply()
        trimToRange(context, start, end)
        return true
    }

    fun isInSyncRange(context: Context, timestamp: Long): Boolean =
        syncRange(context)?.let { timestamp in it.first..it.second } == true

    fun trimToSavedRange(context: Context) {
        syncRange(context)?.let { trimToRange(context, it.first, it.second) }
    }

    private fun trimToRange(context: Context, start: Long, end: Long) {
        val store = preferences(context)
        val edit = store.edit()
        var changed = false
        for ((key, value) in store.all) {
            if (value !is String) continue
            val receipt = decode(value) ?: continue
            val timestamp = receipt["date"] as? Long ?: continue
            if (timestamp !in start..end) {
                edit.remove(key)
                changed = true
            }
        }
        if (changed) edit.apply()
    }

    private fun preferences(context: Context) =
        context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
}
