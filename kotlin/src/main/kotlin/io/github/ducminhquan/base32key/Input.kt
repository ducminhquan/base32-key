package io.github.ducminhquan.base32key

/** formatInput and suggest, kept apart from the codec. */
internal object Input {
    fun format(raw: String, options: KeyOptions): String {
        var o = options.copy(normalize = true)
        if (o.case == KeyCase.AUTO) o = o.copy(case = KeyCase.UPPER)
        var rest = raw
        val p = o.prefix
        if (p.isNotEmpty()) {
            val cleaned = Base32Key.SEPARATORS.replace(raw, "").uppercase()
            if (p.uppercase().startsWith(cleaned)) return cleaned // still typing the prefix
            Base32Key.stripPrefix(raw, o)?.let { rest = it }
        }
        var groups = Base32Key.splitKey(rest, o)
        if (o.groups > 0 && o.grouped && groups.size > o.groups) groups = groups.subList(0, o.groups)
        val key = groups.joinToString(if (o.grouped) "-" else "")
        return if (p.isEmpty()) key else "$p-$key"
    }

    /** What a character may have been meant as. Same table as the npm package. */
    private val LOOKALIKES: Map<Char, String> = mapOf(
        '2' to "Zz", 'Z' to "2", '5' to "Ss", 'S' to "5", '8' to "B", 'B' to "8",
        '6' to "Gb", 'G' to "6C", 'C' to "G", 'U' to "VY", 'V' to "UY", 'Y' to "VU",
        'M' to "N", 'N' to "M", '0' to "DQdq", 'O' to "DQ", '1' to "LJ7ij", 'I' to "LJ",
        'z' to "2", 's' to "5", 'b' to "6", 'g' to "9q", 'q' to "g9", '9' to "gq",
        'u' to "vy", 'v' to "uy", 'y' to "vu", 'm' to "n", 'n' to "m", 'o' to "dq",
        'l' to "ij7", 'i' to "j", 'j' to "i",
    )

    private fun groupCandidates(group: String, alphabet: String): List<String> {
        val out = ArrayList<String>()
        val seen = HashSet<String>().apply { add(group) }
        fun add(c: String) {
            if (seen.add(c)) out.add(c)
        }
        val r = Base32Key.codePoints(group)
        // Two neighbouring characters typed in the wrong order.
        for (i in 0 until r.size - 1) {
            val s = r.toMutableList()
            s[i] = r[i + 1]
            s[i + 1] = r[i]
            add(s.joinToString(""))
        }
        // A character misread as a look-alike.
        r.forEachIndexed { i, ch ->
            val alts = if (ch.length == 1) LOOKALIKES[ch[0]] else null
            alts?.forEach { c ->
                if (alphabet.indexOf(c) >= 0) {
                    val s = r.toMutableList()
                    s[i] = c.toString()
                    add(s.joinToString(""))
                }
            }
        }
        return out
    }

    fun suggest(key: String, options: KeyOptions, limit: Int): List<String> {
        val max = if (limit <= 0) 5 else limit
        val o = options.copy(normalize = true)
        val cases = if (o.case == KeyCase.AUTO) listOf(KeyCase.UPPER, KeyCase.LOWER) else listOf(o.case)
        val results = ArrayList<String>()
        val sep = if (o.grouped) "-" else ""
        for (case in cases) {
            val opts = o.copy(case = case)
            val res = Base32Key.validate(key, opts)
            if (res.valid) return emptyList()
            if (res.code == ErrorCode.INVALID_PREFIX) continue
            val head = if (o.prefix.isEmpty()) "" else "${o.prefix}-"
            val body = format(key, opts.copy(groups = 0)).removePrefix(head)
            val parts = if (o.grouped) body.split("-") else listOf(body)
            // Changing characters cannot add or remove groups.
            if (o.groups > 0 && o.grouped && parts.size != o.groups) continue
            val single = KeyOptions(grouped = o.grouped, checked = o.checked, case = case)
            val choices = ArrayList<List<String>>()
            var ok = true
            for (index in res.invalidGroups) {
                val valid = groupCandidates(parts[index], single.alphabet).filter { Base32Key.validate(it, single).valid }
                if (valid.isEmpty()) {
                    ok = false
                    break
                }
                choices.add(valid)
            }
            if (!ok) continue
            fun combine(depth: Int, picked: List<String>) {
                if (results.size >= max) return
                if (depth == choices.size) {
                    val fixed = parts.toMutableList()
                    res.invalidGroups.forEachIndexed { k, index -> fixed[index] = picked[k] }
                    results.add(head + fixed.joinToString(sep))
                    return
                }
                for (c in choices[depth]) combine(depth + 1, picked + c)
            }
            combine(0, emptyList())
        }
        return results
    }
}
