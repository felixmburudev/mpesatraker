package com.example.pesatrack

import java.text.SimpleDateFormat
import java.util.Locale

object Receipts {
    // M-Pesa codes are usually ten characters; allow the eleven-character code
    // from some reversal receipts too.
    private val header = Regex("""\b([A-Z0-9]{10,12})\s+Confirmed\.\s*""", RegexOption.IGNORE_CASE)
    private const val cash = """KSH\s*([\d,]+(?:\.\d{1,2})?)"""
    private fun amount(text: String, prefix: String): Long? =
        Regex(prefix + cash, RegexOption.IGNORE_CASE).find(text)?.groupValues?.get(1)
            ?.replace(",", "")?.toBigDecimalOrNull()?.movePointRight(2)?.toLong()
    private fun transactionDate(text: String, fallback: Long): Long {
        val match = Regex("""\bon\s+(\d{1,2}/\d{1,2}/\d{2,4})\s+at\s+(\d{1,2}:\d{2}\s+[AP]M)\b""", RegexOption.IGNORE_CASE)
            .find(text) ?: return fallback
        return try {
            SimpleDateFormat("d/M/yy h:mm a", Locale.ENGLISH).parse(
                "${match.groupValues[1]} ${match.groupValues[2].uppercase(Locale.ENGLISH)}",
            )?.time ?: fallback
        } catch (_: Exception) { fallback }
    }
    fun parse(body: String, date: Long): Map<String, Any>? {
        val match = header.find(body) ?: return null
        val text = body.substring(match.range.last + 1)
        val outgoing = Regex("""^(?:You have (sent|paid)\s+$cash|$cash\s+(sent|paid)\s+to\b)""", RegexOption.IGNORE_CASE)
        val kind = when {
            Regex("""\bReversal\b""", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "Reversal"
            text.startsWith("Fuliza M-PESA amount", true) -> "Fuliza"
            text.startsWith("You have received", true) -> "Received"
            outgoing.containsMatchIn(text) -> "Payment"
            else -> "Balance update"
        }
        val wallet = amount(text, """New M-PESA balance is\s*""")
        val debt = amount(text, """(?:Total )?Fuliza M-PESA outstanding amount is\s*""")
        if (kind == "Balance update" && wallet == null && debt == null) return null
        val value = when (kind) {
            "Reversal" -> Regex("""\bReversal\b[\s\S]{0,300}?\bKSH\s*([\d,]+(?:\.\d{1,2})?)""", RegexOption.IGNORE_CASE)
                .find(text)?.groupValues?.get(1)?.replace(",", "")?.toBigDecimalOrNull()?.movePointRight(2)?.toLong()
            "Fuliza" -> amount(text, """Fuliza M-PESA amount is\s*""")
            "Payment", "Received" -> amount(text, "^" + """(?:You have (?:sent|paid|received)\s+)?""")
            else -> 0L
        } ?: return null
        return buildMap {
            put("code", match.groupValues[1].uppercase())
            put("kind", kind)
            val party = Regex("""\b(?:from|to)\s+(.+?)(?=\s+(?:for account|on \d|0\d{2}|\+254)|[.]|$)""", RegexOption.IGNORE_CASE)
                .find(text)?.groupValues?.get(1)?.trim()
            if (kind in listOf("Received", "Payment", "Reversal") && !party.isNullOrEmpty()) put("party", party)
            put("amount", value)
            put("fee", amount(text, """Transaction cost,\s*""") ?: 0L)
            put("accessFee", amount(text, """Access Fee charged\s*""") ?: 0L)
            // For reversals, use the received SMS time so the reversal is
            // counted on the day it happened, not the original payment date
            // mentioned inside the message.
            put("date", if (kind == "Reversal") date else transactionDate(text, date))
            wallet?.let { put("wallet", it) }
            debt?.let { put("debt", it) }
        }
    }
}

