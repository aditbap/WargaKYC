package id.ekyc.sdk.core

/**
 * Minimal zero-dependency JSON parser and serializer shared across `:ekyc-core-jvm`
 * so the core module stays lightweight and compiles without Gson/Jackson/kotlinx.serialization.
 */
object EkycJson {
    fun parse(input: String): Any? = Parser(input).parse()

    @Suppress("UNCHECKED_CAST")
    fun parseObject(input: String): Map<String, Any?> {
        val value = parse(input)
        return value as? Map<String, Any?>
            ?: throw IllegalArgumentException("Expected JSON object")
    }

    fun stringify(value: Any?): String = buildString {
        appendJson(this, value)
    }

    private fun appendJson(sb: StringBuilder, value: Any?) {
        when (value) {
            null -> sb.append("null")
            is Boolean -> sb.append(if (value) "true" else "false")
            is Number -> sb.append(value.toString())
            is String -> appendString(sb, value)
            is Map<*, *> -> {
                sb.append('{')
                var first = true
                for ((k, v) in value) {
                    if (!first) sb.append(',')
                    first = false
                    appendString(sb, k?.toString() ?: "")
                    sb.append(':')
                    appendJson(sb, v)
                }
                sb.append('}')
            }
            is Iterable<*> -> {
                sb.append('[')
                var first = true
                for (item in value) {
                    if (!first) sb.append(',')
                    first = false
                    appendJson(sb, item)
                }
                sb.append(']')
            }
            is Array<*> -> {
                sb.append('[')
                for (i in value.indices) {
                    if (i > 0) sb.append(',')
                    appendJson(sb, value[i])
                }
                sb.append(']')
            }
            else -> appendString(sb, value.toString())
        }
    }

    private fun appendString(sb: StringBuilder, s: String) {
        sb.append('"')
        for (ch in s) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000c' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> {
                    if (ch.code < 0x20) {
                        sb.append("\\u")
                        sb.append(ch.code.toString(16).padStart(4, '0'))
                    } else {
                        sb.append(ch)
                    }
                }
            }
        }
        sb.append('"')
    }

    private class Parser(private val src: String) {
        private var idx = 0

        fun parse(): Any? {
            skipWs()
            val out = parseValue()
            skipWs()
            return out
        }

        private fun skipWs() {
            while (idx < src.length && src[idx].isWhitespace()) idx++
        }

        private fun parseValue(): Any? {
            skipWs()
            if (idx >= src.length) throw IllegalArgumentException("Unexpected end of JSON input")
            return when (src[idx]) {
                '{' -> parseObject()
                '[' -> parseArray()
                '"' -> parseString()
                't' -> { consume("true"); true }
                'f' -> { consume("false"); false }
                'n' -> { consume("null"); null }
                else -> parseNumber()
            }
        }

        private fun consume(literal: String) {
            if (!src.startsWith(literal, idx)) {
                throw IllegalArgumentException("Expected '$literal' at index $idx")
            }
            idx += literal.length
        }

        private fun parseObject(): Map<String, Any?> {
            val map = LinkedHashMap<String, Any?>()
            idx++ // '{'
            skipWs()
            if (idx < src.length && src[idx] == '}') {
                idx++
                return map
            }
            while (true) {
                skipWs()
                val key = parseString()
                skipWs()
                if (idx >= src.length || src[idx] != ':') {
                    throw IllegalArgumentException("Expected ':' at index $idx")
                }
                idx++
                map[key] = parseValue()
                skipWs()
                if (idx >= src.length) throw IllegalArgumentException("Unterminated JSON object")
                when (src[idx]) {
                    ',' -> idx++
                    '}' -> {
                        idx++
                        return map
                    }
                    else -> throw IllegalArgumentException("Expected ',' or '}' at index $idx")
                }
            }
        }

        private fun parseArray(): List<Any?> {
            val list = ArrayList<Any?>()
            idx++ // '['
            skipWs()
            if (idx < src.length && src[idx] == ']') {
                idx++
                return list
            }
            while (true) {
                list.add(parseValue())
                skipWs()
                if (idx >= src.length) throw IllegalArgumentException("Unterminated JSON array")
                when (src[idx]) {
                    ',' -> idx++
                    ']' -> {
                        idx++
                        return list
                    }
                    else -> throw IllegalArgumentException("Expected ',' or ']' at index $idx")
                }
            }
        }

        private fun parseString(): String {
            if (idx >= src.length || src[idx] != '"') {
                throw IllegalArgumentException("Expected '\"' at index $idx")
            }
            idx++
            val sb = StringBuilder()
            while (idx < src.length) {
                val ch = src[idx++]
                when (ch) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (idx >= src.length) throw IllegalArgumentException("Unterminated escape")
                        when (val esc = src[idx++]) {
                            '"', '\\', '/' -> sb.append(esc)
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000c')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (idx + 4 > src.length) {
                                    throw IllegalArgumentException("Invalid unicode escape")
                                }
                                val hex = src.substring(idx, idx + 4)
                                idx += 4
                                sb.append(hex.toInt(16).toChar())
                            }
                            else -> throw IllegalArgumentException("Invalid escape '\\$esc'")
                        }
                    }
                    else -> sb.append(ch)
                }
            }
            throw IllegalArgumentException("Unterminated JSON string")
        }

        private fun parseNumber(): Number {
            val start = idx
            if (src[idx] == '-') idx++
            var isFloat = false
            while (idx < src.length) {
                val ch = src[idx]
                if (ch.isDigit()) {
                    idx++
                } else if (ch == '.' || ch == 'e' || ch == 'E' || ch == '+' || ch == '-') {
                    if ((ch == '+' || ch == '-') && idx == start) break
                    isFloat = true
                    idx++
                } else {
                    break
                }
            }
            val token = src.substring(start, idx)
            return if (isFloat) token.toDouble() else token.toLong()
        }
    }
}
