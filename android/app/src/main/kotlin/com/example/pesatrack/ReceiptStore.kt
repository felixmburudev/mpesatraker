package com.example.pesatrack

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

object ReceiptStore {
    private const val settingsName = "pesa_track_settings"
    private val defaultExpenseCategories = listOf(
        "Food",
        "Transport",
        "Rent",
        "Bills & utilities",
        "Shopping",
        "Entertainment & leisure",
        "Health & medication",
        "Education",
        "Other",
        "Friends to repay",
    )

    fun save(context: Context, receipt: Map<String, Any>): Map<String, Any> {
        val classifiedReceipt = classifyReversal(context, receipt)
        val code = classifiedReceipt["code"] as String
        val kind = classifiedReceipt["kind"] as String
        migrateLegacyDeletedMarkers(context)
        val store = preferences(context)
        if (isReceiptDeleted(store, classifiedReceipt)) {
            return classifiedReceipt + ("deleted" to true)
        }
        val payment = store.getString("$code:Payment", null)?.let(::decode)
        val oldFuliza = store.getString("$code:Fuliza", null)?.let(::decode)
        val previousFuliza = oldFuliza ?: payment?.takeIf { it["paidByFuliza"] == true }
        val stored = when (kind) {
            "Fuliza" -> payment?.let { mergePaymentWithFuliza(it, classifiedReceipt) } ?: classifiedReceipt
            "Payment" -> previousFuliza?.let { mergePaymentWithFuliza(classifiedReceipt, it) } ?: classifiedReceipt
            else -> classifiedReceipt
        }
        if (isReceiptDeleted(store, stored)) {
            return stored + ("deleted" to true)
        }
        val transactionKey = "$code:${stored["kind"]}"
        val savedReceipt = stored + ("receiptId" to receiptStorageKey(stored))
        val json = JSONObject()
        savedReceipt.forEach { (key, value) -> json.put(key, value) }
        val edit = store.edit()
        if (kind == "Payment" || kind == "Fuliza") {
            edit.remove("$code:Payment").remove("$code:Fuliza")
        }
        edit.putString(transactionKey, json.toString()).apply()
        updateAccountBalanceSnapshots(context, listOf(savedReceipt))
        updateFulizaDebtSnapshot(context, savedReceipt)
        return savedReceipt
    }

    fun all(context: Context): List<Map<String, Any>> {
        migrateLegacyDeletedMarkers(context)
        val store = preferences(context)
        val entries = store.all
        val receipts = entries.values.mapNotNull { encoded ->
            if (encoded !is String) return@mapNotNull null
            decode(encoded)
        }.filterNot { entries["${receiptStorageKey(it)}:deleted"] == true }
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

    fun deleted(context: Context): List<Map<String, Any>> {
        migrateLegacyDeletedMarkers(context)
        val store = preferences(context)
        val entries = store.all
        return entries.values.asSequence()
            .filterIsInstance<String>()
            .mapNotNull(::decode)
            .filter { entries["${receiptStorageKey(it)}:deleted"] == true }
            .distinctBy { receiptStorageKey(it) }
            .sortedByDescending { it["date"] as Long }
            .toList()
    }

    private fun decode(encoded: String): Map<String, Any>? = try {
        val json = JSONObject(encoded)
        buildMap<String, Any> {
            for (key in listOf(
                "code", "kind", "party", "transferDirection", "account",
                "reversalDirection", "reversalOfCode",
            )) {
                if (json.has(key)) put(key, json.getString(key))
            }
            for (key in listOf(
                "amount", "fee", "accessFee", "date", "messageDate", "wallet", "walletDate",
                "debt", "debtDate", "fulizaAmount", "shwariWallet", "shwariWalletDate",
                "pochiWallet", "pochiWalletDate",
            )) {
                if (json.has(key)) put(key, json.getLong(key))
            }
            if (json.has("paidByFuliza")) put("paidByFuliza", json.getBoolean("paidByFuliza"))
            if (json.has("fulizaFullyRepaid")) {
                put("fulizaFullyRepaid", json.getBoolean("fulizaFullyRepaid"))
            }
            put("receiptId", "${json.getString("code")}:${json.getString("kind")}")
        }
    } catch (_: Exception) { null }

    private fun classifyReversal(
        context: Context,
        receipt: Map<String, Any>,
    ): Map<String, Any> {
        if (receipt["kind"] != "Reversal" || receipt["reversalDirection"] != null) {
            return receipt
        }
        val originalCode = receipt["reversalOfCode"] as? String
        val originalKind = originalCode?.let { code ->
            preferences(context).all.values.asSequence()
                .filterIsInstance<String>()
                .mapNotNull(::decode)
                .firstOrNull {
                    it["code"] == code && it["kind"] in listOf("Payment", "Received")
                }
                ?.get("kind") as? String
        }
        val direction = if (originalKind == "Payment") "credit" else "debit"
        return receipt + ("reversalDirection" to direction)
    }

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
            (fuliza["debtDate"] ?: fuliza["messageDate"] ?: fuliza["date"])
                ?.let { timestamp ->
                put("debtDate", timestamp)
            }
        }
        fuliza["wallet"]?.let { put("wallet", it) }
        fuliza["messageDate"]?.let { put("messageDate", it) }
        fuliza["wallet"]?.let {
            (fuliza["walletDate"] ?: fuliza["messageDate"] ?: fuliza["date"])
                ?.let { timestamp ->
                put("walletDate", timestamp)
            }
        }
        fuliza["shwariWallet"]?.let {
            (fuliza["shwariWalletDate"] ?: fuliza["messageDate"] ?: fuliza["date"])
                ?.let { timestamp ->
                put("shwariWalletDate", timestamp)
            }
        }
        fuliza["pochiWallet"]?.let {
            (fuliza["pochiWalletDate"] ?: fuliza["messageDate"] ?: fuliza["date"])
                ?.let { timestamp ->
                put("pochiWalletDate", timestamp)
            }
        }
    }

    fun deleteReceipt(context: Context, code: String): Boolean {
        val receipt = storedReceipt(context, code) ?: return false
        val store = preferences(context)
        val receiptKey = receiptStorageKey(receipt)
        if (store.getBoolean("$receiptKey:deleted", false)) return false
        store.edit().putBoolean("$receiptKey:deleted", true).apply()
        applyReceiptBalanceDelta(context, receipt, -1)
        if (changesFulizaDebt(receipt)) recomputeFulizaDebtSnapshot(context)
        return true
    }

    fun restoreReceipt(context: Context, code: String): Boolean {
        val receipt = storedReceipt(context, code) ?: return false
        val store = preferences(context)
        val receiptKey = receiptStorageKey(receipt)
        if (!store.getBoolean("$receiptKey:deleted", false)) return false
        store.edit().remove("$receiptKey:deleted").apply()
        applyReceiptBalanceDelta(context, receipt, 1)
        if (changesFulizaDebt(receipt)) recomputeFulizaDebtSnapshot(context)
        return true
    }

    private fun storedReceipt(context: Context, code: String): Map<String, Any>? =
        all(context).firstOrNull {
            it["receiptId"] == code || it["code"] == code
        }
            ?: preferences(context).all.values.asSequence()
                .filterIsInstance<String>()
                .mapNotNull(::decode)
                .firstOrNull { it["receiptId"] == code || it["code"] == code }

    private fun receiptStorageKey(receipt: Map<String, Any>): String =
        "${receipt["code"]}:${receipt["kind"]}"

    private fun isReceiptDeleted(
        store: ReceiptDatabase,
        receipt: Map<String, Any>,
    ): Boolean = store.getBoolean("${receiptStorageKey(receipt)}:deleted", false)

    private fun changesFulizaDebt(receipt: Map<String, Any>): Boolean =
        receipt["debt"] is Long || receipt["kind"] == "Fuliza" ||
            receipt["kind"] == "Fuliza repayment"

    @Synchronized
    private fun migrateLegacyDeletedMarkers(context: Context) {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        if (settings.getBoolean("deletedMarkersMigrated", false)) return
        val store = preferences(context)
        val legacyMarkers = store.all.filter { (key, value) ->
            key.endsWith(":deleted") && value == true &&
                !key.removeSuffix(":deleted").contains(":")
        }
        if (legacyMarkers.isEmpty()) {
            settings.edit().putBoolean("deletedMarkersMigrated", true).apply()
            return
        }
        val edit = store.edit()
        for ((marker, _) in legacyMarkers) {
            val code = marker.removeSuffix(":deleted")
            val existing = store.all.values.asSequence()
                .filterIsInstance<String>()
                .mapNotNull(::decode)
                .filter { it["code"] == code }
                .toList()
            val kind = existing.firstOrNull { it["kind"] == "Payment" }?.get("kind")
                ?: existing.firstOrNull()?.get("kind")
                ?: "Payment"
            edit.putBoolean("$code:$kind:deleted", true).remove(marker)
        }
        edit.apply()
        settings.edit().putBoolean("deletedMarkersMigrated", true).apply()
    }

    private fun applyReceiptBalanceDelta(
        context: Context,
        receipt: Map<String, Any>,
        factor: Int,
    ) {
        val code = receipt["code"] as? String ?: return
        val date = receipt["date"] as? Long ?: return
        val amount = receipt["amount"] as? Long ?: 0L
        val fees = (receipt["fee"] as? Long ?: 0L) +
            (receipt["accessFee"] as? Long ?: 0L)
        val account = receipt["account"] as? String ?: "M-Pesa"
        val deltas = mutableMapOf<String, Long>()
        when (receipt["kind"]) {
            "Payment" -> if (receipt["paidByFuliza"] != true) {
                deltas[accountBalanceId(account)] = -(amount + fees)
            }
            "Received" -> deltas[accountBalanceId(account)] = amount - fees
            "Reversal" -> deltas[accountBalanceId(account)] =
                if (receipt["reversalDirection"] == "credit") {
                    amount + fees
                } else {
                    -(amount + fees)
                }
            "Fuliza repayment" -> deltas["mpesa"] = -amount
            "Account transfer" -> when (receipt["transferDirection"]) {
                "M-Pesa to M-Shwari" -> {
                    deltas["mpesa"] = -(amount + fees)
                    deltas["shwari"] = amount
                }
                "M-Shwari to M-Pesa" -> {
                    deltas["shwari"] = -amount
                    deltas["mpesa"] = amount - fees
                }
                "M-Pesa to Pochi" -> {
                    deltas["mpesa"] = -(amount + fees)
                    deltas["pochi"] = amount
                }
                "Pochi to M-Pesa" -> {
                    deltas["pochi"] = -amount
                    deltas["mpesa"] = amount - fees
                }
            }
        }
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val edit = settings.edit()
        var changed = false
        for ((id, delta) in deltas) {
            val (balanceKey, dateKey) = when (id) {
                "pochi" -> "lastPochiBalance" to "lastPochiBalanceAt"
                "shwari" -> "lastShwariBalance" to "lastShwariBalanceAt"
                else -> "lastMpesaBalance" to "lastMpesaBalanceAt"
            }
            val balanceAt = settings.getLong(dateKey, Long.MIN_VALUE)
            if (!settings.contains(balanceKey) || balanceAt < date) continue
            val adjustmentKey = when (id) {
                "pochi" -> "deletedPochiBalanceAdjustment"
                "shwari" -> "deletedShwariBalanceAdjustment"
                else -> "deletedMpesaBalanceAdjustment"
            }
            val previousAdjustment = settings.getLong(adjustmentKey, 0L)
            edit.putLong(adjustmentKey, previousAdjustment + factor * delta)
            changed = true
        }
        if (changed) edit.apply()
    }

    private fun accountBalanceId(account: String): String = when {
        account.equals("Pochi", ignoreCase = true) -> "pochi"
        account.equals("M-Shwari", ignoreCase = true) -> "shwari"
        else -> "mpesa"
    }

    fun accountBalances(context: Context): Map<String, Any> {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        return buildMap {
            if (settings.contains("lastFulizaDebt")) {
                put("fulizaDebt", settings.getLong("lastFulizaDebt", 0L))
                put("fulizaDebtAt", settings.getLong("lastFulizaDebtAt", 0L))
            }
            if (settings.contains("lastMpesaBalance")) {
                put("mpesaBalance", settings.getLong("lastMpesaBalance", 0L) + settings.getLong("deletedMpesaBalanceAdjustment", 0L))
                put("mpesaBalanceAt", settings.getLong("lastMpesaBalanceAt", 0L))
            }
            if (settings.contains("lastShwariBalance")) {
                put("shwariBalance", settings.getLong("lastShwariBalance", 0L) + settings.getLong("deletedShwariBalanceAdjustment", 0L))
                put("shwariBalanceAt", settings.getLong("lastShwariBalanceAt", 0L))
            }
            if (settings.contains("lastPochiBalance")) {
                put("pochiBalance", settings.getLong("lastPochiBalance", 0L) + settings.getLong("deletedPochiBalanceAdjustment", 0L))
                put("pochiBalanceAt", settings.getLong("lastPochiBalanceAt", 0L))
            }
        }
    }

    fun inboxCursor(context: Context): Long? {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        return if (settings.contains("lastInboxSmsId")) {
            settings.getLong("lastInboxSmsId", 0L)
        } else null
    }

    fun saveInboxCursor(context: Context, id: Long) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putLong("lastInboxSmsId", id).apply()
    }

    fun prepareFullResync(context: Context, start: Long, end: Long) {
        val store = preferences(context)
        val edit = store.edit()
        for ((key, value) in store.all) {
            if (value !is String) continue
            val receipt = decode(value) ?: continue
            if (isReceiptDeleted(store, receipt)) continue
            val date = receipt["date"] as? Long ?: continue
            if (date in start..end) edit.remove(key)
        }
        edit.apply()

        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val settingsEdit = settings.edit()
            .remove("lastMpesaBalance")
            .remove("lastMpesaBalanceAt")
            .remove("lastShwariBalance")
            .remove("lastShwariBalanceAt")
            .remove("lastPochiBalance")
            .remove("lastPochiBalanceAt")
            .remove("deletedMpesaBalanceAdjustment")
            .remove("deletedShwariBalanceAdjustment")
            .remove("deletedPochiBalanceAdjustment")
        val debtAt = settings.getLong("lastFulizaDebtAt", Long.MIN_VALUE)
        if (debtAt in start..end) {
            settingsEdit.remove("lastFulizaDebt").remove("lastFulizaDebtAt")
        }
        settingsEdit.apply()
    }

    private fun updateFulizaDebtSnapshot(context: Context, receipt: Map<String, Any>) {
        val eventAt = (receipt["debtDate"] as? Long)
            ?: (receipt["messageDate"] as? Long)
            ?: (receipt["date"] as? Long)
            ?: return
        val isDebtUpdate = receipt["debt"] is Long
        val isRepayment = receipt["kind"] == "Fuliza repayment"
        if (!isDebtUpdate && !isRepayment) return

        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val previousAt = settings.getLong("lastFulizaDebtAt", Long.MIN_VALUE)
        if (eventAt < previousAt) return
        val previousDebt = settings.getLong("lastFulizaDebt", 0L)
        val updatedDebt = when {
            isDebtUpdate -> receipt["debt"] as Long
            receipt["fulizaFullyRepaid"] == true -> 0L
            settings.contains("lastFulizaDebt") ->
                (previousDebt - (receipt["amount"] as? Long ?: 0L)).coerceAtLeast(0L)
            else -> return
        }
        settings.edit()
            .putLong("lastFulizaDebt", updatedDebt)
            .putLong("lastFulizaDebtAt", eventAt)
            .apply()
    }

    private fun recomputeFulizaDebtSnapshot(context: Context) {
        var outstanding: Long? = null
        var lastEventAt = Long.MIN_VALUE
        for (receipt in all(context).sortedBy {
            (it["debtDate"] as? Long)
                ?: (it["messageDate"] as? Long)
                ?: (it["date"] as Long)
        }) {
            val eventAt = (receipt["debtDate"] as? Long)
                ?: (receipt["messageDate"] as? Long)
                ?: (receipt["date"] as Long)
            val explicitDebt = receipt["debt"] as? Long
            if (explicitDebt != null) {
                outstanding = explicitDebt
                lastEventAt = eventAt
            } else if (receipt["kind"] == "Fuliza repayment") {
                outstanding = if (receipt["fulizaFullyRepaid"] == true) {
                    0L
                } else {
                    outstanding?.let {
                        (it - (receipt["amount"] as? Long ?: 0L)).coerceAtLeast(0L)
                    }
                }
                if (outstanding != null) lastEventAt = eventAt
            }
        }
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val edit = settings.edit()
        if (outstanding == null) {
            edit.remove("lastFulizaDebt").remove("lastFulizaDebtAt")
        } else {
            edit.putLong("lastFulizaDebt", outstanding)
                .putLong("lastFulizaDebtAt", lastEventAt)
        }
        edit.apply()
    }

    private fun updateAccountBalanceSnapshots(
        context: Context,
        receipts: Iterable<Map<String, Any>>,
    ) {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val edit = settings.edit()
        var changed = false
        val snapshots = receipts.mapNotNull { receipt ->
            val fallbackDate = receipt["date"] as? Long ?: return@mapNotNull null
            listOfNotNull(
                (receipt["wallet"] as? Long)?.let {
                    Triple("mpesa", it, (receipt["walletDate"] as? Long) ?: fallbackDate)
                },
                (receipt["shwariWallet"] as? Long)?.let {
                    Triple("shwari", it, (receipt["shwariWalletDate"] as? Long) ?: fallbackDate)
                },
                (receipt["pochiWallet"] as? Long)?.let {
                    Triple("pochi", it, (receipt["pochiWalletDate"] as? Long) ?: fallbackDate)
                },
            )
        }.flatten().groupBy { it.first }

        for ((account, entries) in snapshots) {
            val (balanceKey, dateKey, adjustmentKey) = when (account) {
                "pochi" -> Triple("lastPochiBalance", "lastPochiBalanceAt", "deletedPochiBalanceAdjustment")
                "shwari" -> Triple("lastShwariBalance", "lastShwariBalanceAt", "deletedShwariBalanceAdjustment")
                else -> Triple("lastMpesaBalance", "lastMpesaBalanceAt", "deletedMpesaBalanceAdjustment")
            }
            val snapshot = entries.maxByOrNull { it.third } ?: continue
            val balance = snapshot.second
            val timestamp = snapshot.third
            val previousDate = settings.getLong(dateKey, Long.MIN_VALUE)
            if (timestamp < previousDate) continue
            edit.putLong(balanceKey, balance).putLong(dateKey, timestamp)
            if (timestamp > previousDate) edit.remove(adjustmentKey)
            changed = true
        }
        if (changed) edit.apply()
    }

    fun notificationsEnabled(context: Context): Boolean =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getBoolean("notificationsEnabled", true)

    fun setNotificationsEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("notificationsEnabled", enabled).apply()
    }

    fun trackingEnabled(context: Context): Boolean =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getBoolean("trackingEnabled", true)

    fun setTrackingEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("trackingEnabled", enabled).apply()
    }

    fun theme(context: Context): String =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getString("theme", "light") ?: "light"

    fun balancesHidden(context: Context): Boolean =
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getBoolean("balancesHidden", false)

    fun setBalancesHidden(context: Context, hidden: Boolean) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("balancesHidden", hidden).apply()
    }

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

    fun categoryPromptSettings(context: Context): Map<String, Any> {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        if (!settings.contains("categoryPromptCutoff")) {
            settings.edit().putLong("categoryPromptCutoff", System.currentTimeMillis()).apply()
        }
        return mapOf(
            "enabled" to settings.getBoolean("categoryPromptsEnabled", true),
            "cutoff" to settings.getLong("categoryPromptCutoff", Long.MAX_VALUE),
        )
    }

    fun setCategoryPromptsEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putBoolean("categoryPromptsEnabled", enabled).apply()
    }

    fun expenseCategoryData(context: Context): Map<String, Any> = mapOf(
        "categories" to expenseCategories(context),
        "assignments" to partyExpenseCategories(context),
        "friendCategory" to (context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .getString("friendCategoryName", "Friends to repay") ?: ""),
    )

    fun expenseCategories(context: Context): List<String> {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val saved = settings.getString("expenseCategories", null)
        if (saved != null) return runCatching {
            val array = JSONArray(saved)
            (0 until array.length()).map { array.getString(it) }
        }.getOrDefault(defaultExpenseCategories)
        val custom = runCatching {
            val array = JSONArray(settings.getString("customExpenseCategories", "[]") ?: "[]")
            (0 until array.length()).mapNotNull { index ->
                array.optString(index).trim().takeIf { it.isNotEmpty() }
            }
        }.getOrDefault(emptyList())
        return (defaultExpenseCategories + custom)
            .distinctBy { it.lowercase(Locale.ROOT) }
    }

    fun addExpenseCategory(context: Context, name: String): List<String>? {
        val category = name.trim()
        if (category.isEmpty() || category.length > 32) return null
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val categories = expenseCategories(context)
        if (categories.any { it.equals(category, ignoreCase = true) }) return categories
        val custom = categories + category
        val json = JSONArray()
        custom.forEach(json::put)
        settings.edit().putString("expenseCategories", json.toString()).apply()
        return expenseCategories(context)
    }

    fun changeExpenseCategory(context: Context, old: String, replacement: String?): Boolean {
        val categories = expenseCategories(context).toMutableList()
        val index = categories.indexOf(old)
        val next = replacement?.trim()
        if (index < 0 || next != null && (next.isEmpty() || next.length > 32 ||
                categories.any { it.equals(next, true) && it != old })) return false
        if (next == null) categories.removeAt(index) else categories[index] = next
        val assignments = partyExpenseCategories(context).toMutableMap()
        for ((party, category) in assignments.toMap()) {
            if (category == old) {
                if (next == null) assignments.remove(party) else assignments[party] = next
            }
        }
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val edit = settings.edit()
            .putString("expenseCategories", JSONArray(categories).toString())
            .putString("partyExpenseCategories", JSONObject(assignments as Map<*, *>).toString())
        val friendName = settings.getString("friendCategoryName", "Friends to repay")
        if (old == friendName) {
            edit.putString("friendCategoryName", next ?: "")
        }
        edit.apply()
        return true
    }

    fun partyExpenseCategories(context: Context): Map<String, String> {
        val settings = context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
        val json = runCatching {
            JSONObject(settings.getString("partyExpenseCategories", "{}") ?: "{}")
        }.getOrDefault(JSONObject())
        return buildMap {
            val keys = json.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                json.optString(key).takeIf { it.isNotEmpty() }?.let { put(key, it) }
            }
        }
    }

    fun hasExpenseCategory(context: Context, party: String): Boolean {
        val key = party.trim().lowercase(Locale.ROOT).replace(Regex("\\s+"), " ")
        if (partyExpenseCategories(context).containsKey(key)) return true
        val words = listOf(
            "food", "hotel", "restaurant", "cafe", "eatery", "kitchen", "pizza", "chicken", "butchery", "grocery", "groceries", "supermarket",
            "transport", "logistics", "travel", "taxi", "uber", "bolt", "matatu", "bus", "fuel", "petrol", "airline", "express", "courier",
            "rent", "landlord", "housing", "apartment", "property", "bet", "betika", "sportybet", "odibets", "sportpesa", "casino", "netflix", "showmax", "cinema", "leisure", "entertainment", "gaming",
            "pharmacy", "chemist", "hospital", "clinic", "medical", "health", "medicine", "water", "electricity", "power", "kplc", "internet", "airtime", "safaricom", "utility",
            "school", "college", "university", "tuition", "education", "shop", "store", "mall", "market",
        )
        return words.any { Regex("\\b${Regex.escape(it)}\\b").containsMatchIn(key) }
    }

    fun setPartyExpenseCategory(
        context: Context,
        party: String,
        category: String,
    ): Boolean {
        val key = party.trim().lowercase(Locale.ROOT).replace(Regex("\\s+"), " ")
        if (key.isEmpty()) return false
        if (category.isNotEmpty() && expenseCategories(context).none { it == category }) {
            return false
        }
        val assignments = partyExpenseCategories(context).toMutableMap()
        if (category.isEmpty()) assignments.remove(key) else assignments[key] = category
        val json = JSONObject()
        assignments.forEach { (partyKey, expenseCategory) ->
            json.put(partyKey, expenseCategory)
        }
        context.getSharedPreferences(settingsName, Context.MODE_PRIVATE)
            .edit().putString("partyExpenseCategories", json.toString()).apply()
        return true
    }

    fun dailySpending(context: Context, start: Long, end: Long): Long =
        ReceiptDatabase.get(context).dailySummaries(start, end).sumOf { it["spent"] ?: 0L }

    fun dailyReceived(context: Context, start: Long, end: Long): Long =
        ReceiptDatabase.get(context).dailySummaries(start, end).sumOf { it["received"] ?: 0L }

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
            if (trackingEnabled(context)) trimToRange(context, start, end)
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
        if (trackingEnabled(context)) trimToRange(context, start, end)
        return true
    }

    fun isInSyncRange(context: Context, timestamp: Long): Boolean =
        syncRange(context)?.let { timestamp in it.first..it.second } == true

    fun trimToSavedRange(context: Context) {
        if (trackingEnabled(context)) {
            syncRange(context)?.let { trimToRange(context, it.first, it.second) }
        }
    }

    private fun trimToRange(context: Context, start: Long, end: Long) {
        val store = preferences(context)
        // Preserve the last known account snapshots before pruning transactions
        // outside the selected history range.
        updateAccountBalanceSnapshots(context, all(context))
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
        ReceiptDatabase.get(context)
}
