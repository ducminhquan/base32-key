package io.github.ducminhquan.base32key

/**
 * A small JSON reader, enough for template definitions, so the library has no
 * dependencies. Objects become [Map]s (in order), arrays [List]s, integers [Long]s,
 * other numbers [Double]s, and `null` becomes null.
 */
internal class Json private constructor(private val s: String) {
    private var i = 0

    companion object {
        fun parse(text: String): Any? {
            val p = Json(text)
            p.ws()
            val v = p.value()
            p.ws()
            if (p.i != text.length) p.fail("unexpected text")
            return v
        }
    }

    private fun fail(what: String): Nothing = throw IllegalArgumentException("invalid JSON at offset $i: $what")

    private fun ws() {
        while (i < s.length && s[i] in " \t\r\n") i++
    }

    private fun expect(c: Char) {
        if (i >= s.length || s[i] != c) fail("expected '$c'")
        i++
    }

    private fun value(): Any? {
        if (i >= s.length) fail("unexpected end")
        return when (val c = s[i]) {
            '{' -> obj()
            '[' -> arr()
            '"' -> str()
            't' -> literal("true", true)
            'f' -> literal("false", false)
            'n' -> literal("null", null)
            else -> if (c == '-' || c in '0'..'9') num() else fail("unexpected '$c'")
        }
    }

    private fun literal(word: String, v: Any?): Any? {
        if (!s.startsWith(word, i)) fail("expected $word")
        i += word.length
        return v
    }

    private fun obj(): Map<String, Any?> {
        expect('{')
        val out = LinkedHashMap<String, Any?>()
        ws()
        if (i < s.length && s[i] == '}') {
            i++
            return out
        }
        while (true) {
            ws()
            val k = str()
            ws()
            expect(':')
            ws()
            out[k] = value()
            ws()
            if (i < s.length && s[i] == ',') {
                i++
                continue
            }
            expect('}')
            return out
        }
    }

    private fun arr(): List<Any?> {
        expect('[')
        val out = ArrayList<Any?>()
        ws()
        if (i < s.length && s[i] == ']') {
            i++
            return out
        }
        while (true) {
            ws()
            out.add(value())
            ws()
            if (i < s.length && s[i] == ',') {
                i++
                continue
            }
            expect(']')
            return out
        }
    }

    private fun str(): String {
        expect('"')
        val b = StringBuilder()
        while (true) {
            if (i >= s.length) fail("unterminated string")
            val c = s[i++]
            when {
                c == '"' -> return b.toString()
                c == '\\' -> {
                    if (i >= s.length) fail("unterminated string")
                    when (val e = s[i++]) {
                        '"', '\\', '/' -> b.append(e)
                        'b' -> b.append('\b')
                        'f' -> b.append('\u000c')
                        'n' -> b.append('\n')
                        'r' -> b.append('\r')
                        't' -> b.append('\t')
                        'u' -> {
                            if (i + 4 > s.length) fail("bad escape")
                            b.append(s.substring(i, i + 4).toIntOrNull(16)?.toChar() ?: fail("bad escape"))
                            i += 4
                        }
                        else -> fail("bad escape")
                    }
                }
                c < ' ' -> fail("control character in string")
                else -> b.append(c)
            }
        }
    }

    private fun num(): Any {
        val start = i
        if (s[i] == '-') i++
        while (i < s.length && s[i] in "0123456789+-.eE") i++
        val t = s.substring(start, i)
        return t.toLongOrNull() ?: t.toDoubleOrNull() ?: fail("bad number '$t'")
    }
}
