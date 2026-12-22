package dev.wasla.wasla.core

object Links {
    private val pattern = Regex("""https?://[^\s<>"]+""", RegexOption.IGNORE_CASE)
    fun isWeb(url: String) = url.length <= 8000 && pattern.matches(url)
    /** The first web link inside shared text. */
    fun find(text: String): String? = pattern.find(text)?.value?.trimEnd('.', ',', ';', ':', '!', '?', ')', ']', '\'')?.takeIf(::isWeb)
}

object LinkMessage {
    fun of(text: String) = Links.find(text)?.let { Messages.message("link_open").put("url", it) }
}
