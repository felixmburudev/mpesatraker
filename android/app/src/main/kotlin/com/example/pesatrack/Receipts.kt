package com.example.pesatrack

import java.text.SimpleDateFormat
import java.util.Locale

object Receipts {
    // M-Pesa codes are usually ten characters; allow the eleven-character code
    // from some reversal receipts too.
    private val header = Regex("""\b([A-Z0-9]{10,12})\s+Confirmed[.,]\s*""", RegexOption.IGNORE_CASE)
    private const val cash = """KSH\s*\.?\s*([\d,]+(?:\.\d{1,2})?)"""
    private fun amount(text: String, prefix: String): Long? =
        Regex(prefix + cash, RegexOption.IGNORE_CASE).find(text)?.groupValues?.get(1)
            ?.replace(",", "")?.toBigDecimalOrNull()?.movePointRight(2)?.toLong()
    private fun balanceAmount(text: String, prefix: String): Long? =
        Regex(
            prefix + """(?:KSH\s*\.?\s*)?([\d,]+(?:\.\d{1,2})?)""",
            RegexOption.IGNORE_CASE,
        ).find(text)?.groupValues?.get(1)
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
        val fromShwari = Regex(
            """\b(?:transferred|received|withdrawn)\s+from\s+M[- ]?Shwari(?:\s+account)?\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val toShwari = Regex(
            """\b(?:transferred|sent|paid)\s+to\s+M[- ]?Shwari(?:\s+account)?\b|\bdeposited\s+(?:to|into)\s+M[- ]?Shwari(?:\s+account)?\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val fromPochi = Regex(
            """\b(?:transferred|moved|withdrawn)\s+from\s+(?:your\s+)?Pochi(?:\s+la\s+Biashara)?(?:\s+account)?\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val toPochi = Regex(
            """\b(?:transferred|moved)\s+from\s+(?:your\s+)?M-PESA(?:\s+account)?\s+to\s+(?:your\s+)?Pochi(?:\s+la\s+Biashara)?(?:\s+account)?\b|\b(?:transferred|moved|sent|paid)\s+to\s+(?:your\s+)?Pochi(?:\s+la\s+Biashara)?(?:\s+account)?\b|\bdeposited\s+(?:to|into)\s+(?:your\s+)?Pochi(?:\s+la\s+Biashara)?(?:\s+account)?\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val incoming = Regex(
            """^(?:You have received\s+$cash|$cash\s+(?:received|credited)\s+(?:from|to|into)\b)""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val fulizaRepayment = Regex(
            """\bused\s+to\s+(?:partially|fully)\s+pay\s+your\s+outstanding\s+Fuliza\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val fulizaFullyRepaid = Regex(
            """\bused\s+to\s+fully\s+pay\s+your\s+outstanding\s+Fuliza\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val reversalCredit = Regex(
            """\bis\s+credited\s+to\s+your\s+M-PESA\s+account\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val reversalDebit = Regex(
            """\bis\s+debited\s+from\s+your\s+M-PESA\s+account\b""",
            RegexOption.IGNORE_CASE,
        ).containsMatchIn(text)
        val reversalOfCode = Regex(
            """\bReversal\s+of\s+transaction\s+([A-Z0-9]{10,12})\b""",
            RegexOption.IGNORE_CASE,
        ).find(text)?.groupValues?.get(1)?.uppercase()
        val kind = when {
            Regex("""\bReversal\b""", RegexOption.IGNORE_CASE).containsMatchIn(text) -> "Reversal"
            fulizaRepayment -> "Fuliza repayment"
            text.startsWith("Fuliza M-PESA amount", true) -> "Fuliza"
            fromShwari || toShwari || fromPochi || toPochi -> "Account transfer"
            incoming -> "Received"
            outgoing.containsMatchIn(text) -> "Payment"
            else -> "Balance update"
        }
        val wallet = balanceAmount(text, """(?:(?:New|Your)\s+)?M-PESA(?:\s+account)?\s+balance is\s*""")
        val shwariWallet = balanceAmount(text, """M-Shwari (?:account )?balance is\s*""")
        val pochiWallet = balanceAmount(text, """(?:New\s+)?Pochi(?:\s+la\s+Biashara)?(?:\s+account)?\s+balance is\s*""")
        val debt = amount(text, """(?:Total )?Fuliza M-PESA outstanding amount is\s*""")
        if (kind == "Balance update" && wallet == null && shwariWallet == null && pochiWallet == null && debt == null) return null
        val value = when (kind) {
            "Reversal" -> Regex(
                """\bKSH\s*([\d,]+(?:\.\d{1,2})?)\s+is\s+(?:debited|credited)\b""",
                RegexOption.IGNORE_CASE,
            ).find(text)?.groupValues?.get(1)?.replace(",", "")
                ?.toBigDecimalOrNull()?.movePointRight(2)?.toLong()
                ?: Regex("""\bReversal\b[\s\S]{0,300}?\bKSH\s*([\d,]+(?:\.\d{1,2})?)""", RegexOption.IGNORE_CASE)
                    .find(text)?.groupValues?.get(1)?.replace(",", "")
                    ?.toBigDecimalOrNull()?.movePointRight(2)?.toLong()
            "Account transfer" -> amount(text, "^")
                ?: amount(text, """\b(?:transferred|moved|sent|paid|deposited)\s+""")
            "Fuliza repayment" -> amount(text, "^")
            "Fuliza" -> amount(text, """Fuliza M-PESA amount is\s*""")
            "Payment", "Received" -> amount(text, "^" + """(?:You have (?:sent|paid|received)\s+)?""")
            else -> 0L
        } ?: return null
        val transactionTimestamp = transactionDate(text, date)
        return buildMap {
            put("code", match.groupValues[1].uppercase())
            put("kind", kind)
            if (kind == "Reversal" && reversalCredit) put("reversalDirection", "credit")
            if (kind == "Reversal" && reversalDebit) put("reversalDirection", "debit")
            if (kind == "Reversal" && reversalOfCode != null) put("reversalOfCode", reversalOfCode)
            if (fulizaFullyRepaid) {
                put("fulizaFullyRepaid", true)
                // Safaricom confirms this repayment has cleared the M-Pesa
                // Fuliza debt; the balance in the same SMS is now spendable.
                put("debt", 0L)
            }
            val party = Regex("""\b(?:from|to)\s+(.+?)(?=\s+(?:for account|on \d|0\d{2}|\+254)|[.]|$)""", RegexOption.IGNORE_CASE)
                .find(text)?.groupValues?.get(1)?.trim()
            if (kind in listOf("Received", "Payment") && !party.isNullOrEmpty()) put("party", party)
            if (kind == "Account transfer") {
                val direction = when {
                    fromPochi -> "Pochi to M-Pesa"
                    toPochi -> "M-Pesa to Pochi"
                    fromShwari -> "M-Shwari to M-Pesa"
                    else -> "M-Pesa to M-Shwari"
                }
                put("transferDirection", direction)
            }
            val account = when {
                pochiWallet != null || Regex("""\bPochi(?:\s+la\s+Biashara)?\b""", RegexOption.IGNORE_CASE).containsMatchIn(text) && kind != "Account transfer" -> "Pochi"
                shwariWallet != null -> "M-Shwari"
                else -> "M-Pesa"
            }
            put("account", account)
            put("amount", value)
            put("fee", amount(text, """Transaction cost\s*,?\s*""") ?: 0L)
            put("accessFee", amount(text, """Access Fee charged\s*""") ?: 0L)
            put("messageDate", date)
            // Reversal receipts include the reversal's own timestamp, not the
            // original transaction timestamp.
            put("date", transactionTimestamp)
            wallet?.let {
                put("wallet", it)
                put("walletDate", transactionTimestamp)
            }
            shwariWallet?.let {
                put("shwariWallet", it)
                put("shwariWalletDate", transactionTimestamp)
            }
            pochiWallet?.let {
                put("pochiWallet", it)
                put("pochiWalletDate", transactionTimestamp)
            }
            debt?.let {
                put("debt", it)
                put("debtDate", transactionTimestamp)
            }
            if (fulizaRepayment) put("debtDate", transactionTimestamp)
        }
    }
}

