package io.github.ducminhquan.base32key

import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Random
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Human-friendly Base32 keys with a check digit per group, such as `222ET-3ZZGN`.
 *
 * This is a port of the base32-key npm package (encoding, per-group errors, normalized
 * input, prefixes, random and HMAC-signed keys, input formatting and suggestions). It is
 * tested against the same test vectors, so keys are interchangeable with the npm package
 * and the Python and Go ports. Key templates are in [KeyTemplate].
 */
public object Base32Key {
    /** The library version. */
    public const val VERSION: String = "3.2.0"

    /** The uppercase alphabet. */
    public const val UPPER: String = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"

    /** The lowercase alphabet. */
    public const val LOWER: String = "abcdefghijkmnpqrstuvwxyz23456789"

    /** The largest byte length a `withLength` key can store. */
    public const val MAX_LENGTH_PREFIXED_BYTES: Int = 0xfffff

    /** The signature length of [signKey] and [verifyKey] by default. */
    public const val DEFAULT_TAG_BYTES: Int = 5

    private val CRC5 = intArrayOf(
        0, 5, 10, 15, 20, 17, 30, 27, 13, 8, 7, 2, 25, 28, 19, 22,
        26, 31, 16, 21, 14, 11, 4, 1, 23, 18, 29, 24, 3, 6, 9, 12,
    )

    private val LEADING_SEPARATORS = Regex("^[\\s-]+")
    internal val SEPARATORS = Regex("[\\s-]+")
    private val HEX = Regex("^[0-9a-f]+$")

    private val defaultRandom: Random by lazy { SecureRandom() }

    internal fun crc5(digits: List<Int>): Int {
        var crc = 0
        for (d in digits) crc = CRC5[d xor crc]
        return crc
    }

    private fun addPrefix(key: String, prefix: String): String = if (prefix.isEmpty()) key else "$prefix-$key"

    /** Removes the prefix from the front of [key]; null when the key does not start with it. */
    internal fun stripPrefix(key: String, o: KeyOptions): String? {
        val p = o.prefix
        if (p.isEmpty()) return key
        if (!o.normalize) return if (key.startsWith("$p-")) key.substring(p.length + 1) else null
        val cleaned = LEADING_SEPARATORS.replace(key, "")
        return if (cleaned.length >= p.length && cleaned.regionMatches(0, p, 0, p.length, ignoreCase = true)) {
            cleaned.substring(p.length)
        } else {
            null
        }
    }

    internal fun fold(s: String, case: KeyCase): String = if (case == KeyCase.LOWER) s.lowercase() else s.uppercase()

    internal fun splitKey(key: String, o: KeyOptions): List<String> {
        if (!o.normalize) return key.split("-")
        val folded = fold(SEPARATORS.replace(key, ""), o.case)
        if (!o.grouped) return listOf(folded)
        // Split by character, not UTF-16 unit, so non-ASCII input stays whole.
        val chars = codePoints(folded)
        if (chars.isEmpty()) return listOf("")
        return chars.chunked(o.groupSize) { it.joinToString("") }
    }

    internal fun codePoints(s: String): List<String> {
        val out = ArrayList<String>(s.length)
        var i = 0
        while (i < s.length) {
            val n = Character.charCount(s.codePointAt(i))
            out.add(s.substring(i, i + n))
            i += n
        }
        return out
    }

    private fun encodeKey(digits: List<Int>, o: KeyOptions, keepLeadingZeros: Boolean): String {
        val alphabet = o.alphabet
        if (o.grouped) {
            val groups = digits.chunked(4) { group ->
                encodeDigits(if (o.checked) group + crc5(group) else group, alphabet)
            }
            return addPrefix(groups.joinToString("-"), o.prefix)
        }
        val all = if (o.checked) digits + crc5(digits) else digits
        var i = 0
        while (!keepLeadingZeros && i + 1 < all.size && all[i] == 0) i++
        return addPrefix(encodeDigits(all.subList(i, all.size), alphabet), o.prefix)
    }

    private fun encodeDigits(digits: List<Int>, alphabet: String): String {
        val b = StringBuilder(digits.size)
        for (d in digits) b.append(alphabet[d])
        return b.toString()
    }

    /** Encodes a hex string (an optional `0x` prefix is allowed). */
    @JvmStatic
    @JvmOverloads
    public fun fromHex(hex: String, options: KeyOptions = KeyOptions.DEFAULT): String {
        options.checkPrefix()
        var h = hex
        if (h.length >= 2 && (h.startsWith("0x") || h.startsWith("0X"))) h = h.substring(2)
        h = h.lowercase()
        if (!HEX.matches(h)) throw Base32KeyException(ErrorCode.INVALID_HEX, "Invalid hex string: \"$hex\"")
        val r = h.length % 5
        if (r != 0) h = "0".repeat(5 - r) + h
        val digits = ArrayList<Int>(h.length / 5 * 4)
        for (i in h.indices step 5) {
            val word = h.substring(i, i + 5).toInt(16)
            digits.add((word shr 15) and 31)
            digits.add((word shr 10) and 31)
            digits.add((word shr 5) and 31)
            digits.add(word and 31)
        }
        return encodeKey(digits, options, false)
    }

    /** Returns the hex of one group, or the error code. */
    private fun decodeGroup(group: String, o: KeyOptions): Pair<String?, ErrorCode?> {
        val alphabet = o.alphabet
        val digits = ArrayList<Int>(group.length)
        for (c in codePoints(group)) {
            val d = if (c.length == 1) alphabet.indexOf(c[0]) else -1
            if (d < 0) return null to ErrorCode.INVALID_CHARACTER
            digits.add(d)
        }
        if (digits.isEmpty() || (o.grouped && digits.size != o.groupSize)) return null to ErrorCode.INVALID_LENGTH
        if (o.checked) {
            val check = digits.removeAt(digits.size - 1)
            if (crc5(digits) != check) return null to ErrorCode.CHECKSUM_MISMATCH
        }
        while (digits.size % 4 != 0) digits.add(0, 0)
        val b = StringBuilder()
        for (i in digits.indices step 4) {
            val word = (digits[i] shl 15) or (digits[i + 1] shl 10) or (digits[i + 2] shl 5) or digits[i + 3]
            b.append(word.toString(16).padStart(5, '0'))
        }
        return b.toString() to null
    }

    private class Analysis(val hex: String, val result: ValidationResult, val expected: Int, val actual: Int)

    private fun analyzeWith(key: String, o: KeyOptions): Analysis {
        val body = stripPrefix(key, o)
            ?: return Analysis("", ValidationResult(false, emptyList(), ErrorCode.INVALID_PREFIX), 0, 0)
        val groups = splitKey(body, o)
        val b = StringBuilder()
        val invalid = ArrayList<Int>()
        var code: ErrorCode? = null
        groups.forEachIndexed { i, group ->
            val (h, err) = decodeGroup(group, o)
            if (err != null) {
                invalid.add(i)
                if (code == null) code = err
            } else {
                b.append(h)
            }
        }
        var expected = 0
        var actual = 0
        val want = o.groups
        if (want > 0 && o.grouped && groups.size != want) {
            // Flag the missing groups, or the extra ones.
            for (i in minOf(groups.size, want) until maxOf(groups.size, want)) invalid.add(i)
            invalid.sort()
            if (code == null) code = ErrorCode.INVALID_LENGTH
            expected = want
            actual = groups.size
        }
        return Analysis(b.toString(), ValidationResult(code == null, invalid, code), expected, actual)
    }

    private fun analyze(key: String, o: KeyOptions): Analysis {
        if (o.case != KeyCase.AUTO) return analyzeWith(key, o)
        val upper = analyzeWith(key, o.copy(case = KeyCase.UPPER))
        if (upper.result.valid) return upper
        val lower = analyzeWith(key, o.copy(case = KeyCase.LOWER))
        return if (lower.result.valid || lower.result.invalidGroups.size < upper.result.invalidGroups.size) lower else upper
    }

    /**
     * Checks a key without throwing. `groups` is ignored when it is negative or the key is
     * not grouped ([toHex] reports those as errors).
     */
    @JvmStatic
    @JvmOverloads
    public fun validate(key: String, options: KeyOptions = KeyOptions.DEFAULT): ValidationResult =
        analyze(key, options).result

    private fun describe(code: ErrorCode): String = when (code) {
        ErrorCode.INVALID_CHARACTER -> "a character outside the alphabet"
        ErrorCode.INVALID_LENGTH -> "the wrong length"
        else -> "a check digit that does not match"
    }

    private fun paddedHex(key: String, o: KeyOptions): String {
        o.checkPrefix()
        o.checkGroups()
        val a = analyze(key, o)
        val res = a.result
        val code = res.code ?: return a.hex
        if (code == ErrorCode.INVALID_PREFIX) {
            throw Base32KeyException(code, "Invalid key: expected the prefix \"${o.prefix}\"")
        }
        if (a.expected > 0) {
            throw Base32KeyException(
                ErrorCode.INVALID_LENGTH,
                "Invalid key: expected ${a.expected} groups, got ${a.actual}",
                res.invalidGroups,
            )
        }
        val where = if (res.invalidGroups.size == 1) {
            "group ${res.invalidGroups[0] + 1} has"
        } else {
            "groups ${res.invalidGroups.joinToString(", ") { (it + 1).toString() }} have"
        }
        throw Base32KeyException(code, "Invalid key: $where ${describe(code)}", res.invalidGroups)
    }

    internal fun paddedHexInternal(key: String, o: KeyOptions): String = paddedHex(key, o)

    /** Decodes a key to a lowercase hex string without leading zeros. */
    @JvmStatic
    @JvmOverloads
    public fun toHex(key: String, options: KeyOptions = KeyOptions.DEFAULT): String =
        paddedHex(key, options).trimStart('0').ifEmpty { "0" }

    /**
     * Encodes bytes. With [withLength] the first group stores the byte count, so leading
     * zero bytes survive and keys that were cut short are detected.
     */
    @JvmStatic
    @JvmOverloads
    public fun fromBytes(data: ByteArray, withLength: Boolean = false, options: KeyOptions = KeyOptions.DEFAULT): String {
        var h = Hex.encode(data)
        if (!withLength) {
            require(data.isNotEmpty()) { "cannot encode empty bytes without withLength" }
            return fromHex(h, options)
        }
        require(options.grouped) { "withLength requires grouped keys" }
        require(data.size <= MAX_LENGTH_PREFIXED_BYTES) { "withLength supports at most $MAX_LENGTH_PREFIXED_BYTES bytes" }
        val r = h.length % 5
        if (r != 0) h = "0".repeat(5 - r) + h
        return fromHex(data.size.toString(16).padStart(5, '0') + h, options)
    }

    /** Decodes a key made by [fromBytes]. */
    @JvmStatic
    @JvmOverloads
    public fun toBytes(key: String, withLength: Boolean = false, options: KeyOptions = KeyOptions.DEFAULT): ByteArray {
        if (!withLength) {
            val h = toHex(key, options)
            return Hex.decode(if (h.length % 2 == 1) "0$h" else h)
        }
        require(options.grouped) { "withLength requires grouped keys" }
        val h = paddedHex(key, options)
        val n = h.substring(0, 5).toInt(16)
        val data = h.substring(5)
        val expected = (n * 2 + 4) / 5 * 5
        if (data.length != expected || data.substring(0, expected - n * 2).any { it != '0' }) {
            throw Base32KeyException(
                ErrorCode.INVALID_LENGTH,
                "Invalid key: a $n-byte value needs ${expected / 5 + 1} groups, got ${h.length / 5}",
            )
        }
        return Hex.decode(data.substring(expected - n * 2))
    }

    /**
     * Decodes a key made by [fromBytes] without `withLength` and left-pads the result with
     * zero bytes to [length] bytes. A value that needs more bytes gives
     * [ErrorCode.INVALID_LENGTH].
     */
    @JvmStatic
    @JvmOverloads
    public fun toBytes(key: String, length: Int, options: KeyOptions = KeyOptions.DEFAULT): ByteArray {
        require(length >= 0) { "length must not be negative, got $length" }
        var data = toBytes(key, false, options)
        if (data.size == 1 && data[0] == 0.toByte()) data = ByteArray(0)
        if (data.size > length) {
            throw Base32KeyException(
                ErrorCode.INVALID_LENGTH,
                "Invalid key: the value needs ${data.size} bytes, more than $length",
            )
        }
        return ByteArray(length - data.size) + data
    }

    /**
     * Returns a random key, for example a product key or a voucher code, with [groups]
     * groups of 20 random bits. [filter] can reject a candidate (e.g. a key already in
     * use); after [maxAttempts] rejections in a row it throws [ErrorCode.GENERATION_FAILED].
     * [random] defaults to a [SecureRandom].
     */
    @JvmStatic
    @JvmOverloads
    public fun generateKey(
        groups: Int = 4,
        options: KeyOptions = KeyOptions.DEFAULT,
        maxAttempts: Int = 100,
        random: Random? = null,
        filter: KeyFilter? = null,
    ): String {
        require(groups >= 1 && maxAttempts >= 1) { "groups and maxAttempts must be positive, got $groups and $maxAttempts" }
        options.checkPrefix()
        val rng = random ?: defaultRandom
        val buf = ByteArray(groups * 4)
        repeat(maxAttempts) {
            rng.nextBytes(buf)
            // 256 is a multiple of 32, so masking keeps the digits uniform.
            val key = encodeKey(buf.map { it.toInt() and 31 }, options, true)
            if (filter == null || filter.accept(key)) return key
        }
        throw Base32KeyException(ErrorCode.GENERATION_FAILED, "No key accepted by filter after $maxAttempts attempts")
    }

    private fun resolveTagBytes(tagBytes: Int): Int {
        require(tagBytes in 4..32) { "tagBytes must be from 4 to 32, got $tagBytes" }
        return tagBytes
    }

    internal fun hmac(secret: ByteArray, vararg parts: ByteArray): ByteArray {
        require(secret.isNotEmpty()) { "the signing secret must not be empty" }
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secret, "HmacSHA256"))
        for (p in parts) mac.update(p)
        return mac.doFinal()
    }

    /**
     * Makes a key that carries [payload] and an HMAC-SHA256 tag of [tagBytes] bytes, so
     * only someone with [secret] can create valid keys. The keys are the same as `signKey`
     * in the npm package. `grouped` is ignored: signed keys are always grouped.
     */
    @JvmStatic
    @JvmOverloads
    public fun signKey(
        payload: ByteArray,
        secret: ByteArray,
        tagBytes: Int = DEFAULT_TAG_BYTES,
        options: KeyOptions = KeyOptions.DEFAULT,
    ): String {
        val n = resolveTagBytes(tagBytes)
        val tag = hmac(secret, payload).copyOf(n)
        return fromBytes(payload + tag, true, options.copy(grouped = true))
    }

    /**
     * Checks a key made by [signKey] and returns its payload. A mistyped key gives the
     * usual [Base32KeyException]; a well-formed key that was not signed with [secret]
     * gives [ErrorCode.INVALID_SIGNATURE].
     */
    @JvmStatic
    @JvmOverloads
    public fun verifyKey(
        key: String,
        secret: ByteArray,
        tagBytes: Int = DEFAULT_TAG_BYTES,
        options: KeyOptions = KeyOptions.DEFAULT,
    ): ByteArray {
        val n = resolveTagBytes(tagBytes)
        require(secret.isNotEmpty()) { "the signing secret must not be empty" }
        val signed = toBytes(key, true, options.copy(grouped = true))
        if (signed.size < n) {
            throw Base32KeyException(ErrorCode.INVALID_SIGNATURE, "Invalid key: too short to carry a signature")
        }
        val payload = signed.copyOfRange(0, signed.size - n)
        val got = signed.copyOfRange(signed.size - n, signed.size)
        if (!MessageDigest.isEqual(got, hmac(secret, payload).copyOf(n))) {
            throw Base32KeyException(ErrorCode.INVALID_SIGNATURE, "Invalid key: the signature does not match")
        }
        return payload
    }

    /**
     * Formats raw user input as a key: drops whitespace, applies the letter case and puts
     * hyphens between groups. Partial input is fine, and characters outside the alphabet
     * are kept so [validate] can flag them. With `groups`, input beyond that many groups is
     * dropped. [KeyCase.AUTO] formats as uppercase. The same as `formatInput` in the npm package.
     */
    @JvmStatic
    @JvmOverloads
    public fun formatInput(raw: String, options: KeyOptions = KeyOptions.DEFAULT): String =
        Input.format(raw, options)

    /**
     * Returns up to [limit] valid keys close to a mistyped one, for a "Did you mean" hint.
     * Each invalid group is repaired by swapping two neighbouring characters or replacing a
     * look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q …). Input is always normalized. Returns an
     * empty list for a valid key or when nothing close is found. Gives the same
     * suggestions as `suggest` in the npm package.
     */
    @JvmStatic
    @JvmOverloads
    public fun suggest(key: String, options: KeyOptions = KeyOptions.DEFAULT, limit: Int = 5): List<String> =
        Input.suggest(key, options, limit)
}

/** Accepts or rejects a candidate of [Base32Key.generateKey]. */
public fun interface KeyFilter {
    public fun accept(key: String): Boolean
}

internal object Hex {
    private const val DIGITS = "0123456789abcdef"

    fun encode(data: ByteArray): String {
        val b = StringBuilder(data.size * 2)
        for (x in data) {
            val v = x.toInt() and 0xff
            b.append(DIGITS[v shr 4]).append(DIGITS[v and 15])
        }
        return b.toString()
    }

    fun decode(h: String): ByteArray {
        require(h.length % 2 == 0) { "odd hex length" }
        return ByteArray(h.length / 2) { i -> h.substring(2 * i, 2 * i + 2).toInt(16).toByte() }
    }
}
