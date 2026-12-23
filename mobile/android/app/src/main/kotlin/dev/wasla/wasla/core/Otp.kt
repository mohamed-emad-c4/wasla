package dev.wasla.wasla.core

/** Finds the verification code in a message. Nothing here is stored or logged. */
object Otp {
    private val keyword = Regex(
        "(?<![a-z])(otp|one[- ]?time|passcode|password|pin|code|verification|verify|2fa)(?![a-z])" +
            "|كود|رمز|التحقق|التفعيل|الرقم السري|كلمة السر|كلمة المرور",
        RegexOption.IGNORE_CASE)
    /** A code that buys something is not a verification code. */
    private val offer = Regex("promo|coupon|discount|voucher|خصم|كوبون|عرض", RegexOption.IGNORE_CASE)
    /** 4 to 8 digits, or two groups of three; not part of a longer number, an amount, a date or a masked card. */
    private val candidate = Regex("(?<![\\d*#+/.,:])(?<!\\d[- ])(\\d{3}[- ]\\d{3}|\\d{4,8})(?![\\d*/:]|[.,]\\d|[- ]\\d)")
    private val notCodeBefore = Regex("(ending( in| with)?|x{2,}|card( no\\.?| number)?|account|egp|usd|sar|aed|le|تنتهي( ب[ـ]?)?|المنتهي[ةه]( ب[ـ]?)?|بطاقة( رقم)?|حساب( رقم)?|مبلغ|بقيمة|رقم العملية)\\s*[:#-]?\\s*$", RegexOption.IGNORE_CASE)
    private val currencyAfter = Regex("^\\s*(egp|usd|sar|aed|le\\b|جنيه|ج\\.م|ريال|درهم|دولار|%)", RegexOption.IGNORE_CASE)

    fun find(message: String): String? {
        val text = ascii(message)
        val words = keyword.findAll(text).map { it.range }.toList()
        if (words.isEmpty() || offer.containsMatchIn(text)) return null
        return candidate.findAll(text)
            .filter { !notCodeBefore.containsMatchIn(text.substring(0, it.range.first)) && !currencyAfter.containsMatchIn(text.substring(it.range.last + 1)) }
            .map { it to words.minOf { w -> if (w.last < it.range.first) it.range.first - w.last else w.first - it.range.last } }
            .filter { it.second <= NEAR }
            .minByOrNull { it.second }?.first?.value?.filter(Char::isDigit)
    }

    /** Arabic-Indic digits become the ones a sign-in field accepts. */
    private fun ascii(value: String) = String(CharArray(value.length) {
        val c = value[it]
        when (c) { in '٠'..'٩' -> '0' + (c - '٠'); in '۰'..'۹' -> '0' + (c - '۰'); else -> c }
    })

    private const val NEAR = 60
}
