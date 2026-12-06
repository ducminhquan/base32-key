package io.github.ducminhquan.base32key

import java.math.BigInteger
import java.security.MessageDigest
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeParseException

/** The type of a [TemplateField]. */
public enum class FieldType(internal val json: String) {
    UINT("uint"),
    DATE("date"),
    ENUM("enum"),
    BOOL("bool"),
}

/**
 * One field of a key template. Use the factory methods: [uint], [date], [enumOf], [bool].
 */
public class TemplateField private constructor(
    public val name: String,
    public val type: FieldType,
    /** The width of a uint (1 to 48) or a date (8 to 24, default 16, which reaches 2199-06-06). */
    public val bits: Int,
    /** uint only: values are multiples of [unit], stored divided by it. */
    public val unit: Long,
    /** enum only: 2 to 256 distinct names. */
    public val values: List<String>,
) {
    override fun equals(other: Any?): Boolean = other is TemplateField && other.name == name &&
        other.type == type && other.bits == bits && other.unit == unit && other.values == values

    override fun hashCode(): Int = listOf(name, type, bits, unit, values).hashCode()

    override fun toString(): String = "TemplateField(name=$name, type=${type.json}, bits=$bits, unit=$unit, values=$values)"

    public companion object {
        /** An unsigned integer of [bits] bits (1 to 48), stored as `value / unit`. */
        @JvmStatic
        @JvmOverloads
        public fun uint(name: String, bits: Int, unit: Long = 1): TemplateField =
            TemplateField(name, FieldType.UINT, bits, unit, emptyList())

        /** A date, stored as days since 2020-01-01 in [bits] bits (8 to 24). */
        @JvmStatic
        @JvmOverloads
        public fun date(name: String, bits: Int = 16): TemplateField =
            TemplateField(name, FieldType.DATE, bits, 1, emptyList())

        /** One of 2 to 256 names. */
        @JvmStatic
        public fun enumOf(name: String, values: List<String>): TemplateField =
            TemplateField(name, FieldType.ENUM, 0, 1, values.toList())

        /** One of [values]. */
        @JvmStatic
        public fun enumOf(name: String, vararg values: String): TemplateField = enumOf(name, values.toList())

        /** true or false, in one bit. */
        @JvmStatic
        public fun bool(name: String): TemplateField = TemplateField(name, FieldType.BOOL, 1, 1, emptyList())
    }
}

/**
 * Describes a kind of key, in the same layout as `defineKeyTemplate` in the npm package
 * and the JSON of SPEC.md (see [KeyTemplate.parse]).
 */
public data class TemplateDefinition @JvmOverloads constructor(
    /** 0 to 255, tells templates apart. */
    val id: Int,
    val fields: List<TemplateField>,
    /** Names a date field: [KeyTemplate.verify] rejects the key after that date. */
    val expires: String? = null,
    /** The signature length, 4 to 32. 0 means no signature, which needs [encrypt]. */
    val tagBytes: Int = 5,
    /** Scramble the fields with the secret, so serial numbers and amounts cannot be read or counted from the key. */
    val encrypt: Boolean = false,
    val prefix: String = "",
    /** [KeyCase.UPPER] (default) or [KeyCase.LOWER]. */
    val case: KeyCase = KeyCase.UPPER,
) {
    public fun withExpires(expires: String?): TemplateDefinition = copy(expires = expires)

    public fun withTagBytes(tagBytes: Int): TemplateDefinition = copy(tagBytes = tagBytes)

    public fun withEncrypt(encrypt: Boolean): TemplateDefinition = copy(encrypt = encrypt)

    public fun withPrefix(prefix: String): TemplateDefinition = copy(prefix = prefix)

    public fun withCase(case: KeyCase): TemplateDefinition = copy(case = case)
}

/** The template that fits a key and the key's values, from [KeyTemplate.verifyAny]. */
public data class TemplateMatch(val template: KeyTemplate, val values: Map<String, Any>)

/** Ready-made definitions. Change the copy they return, e.g. `voucher().withPrefix("LC")`. */
public object Presets {
    /** Template 1: campaign, expires, amount (multiples of 1000) and serial, in 6 groups. */
    @JvmStatic
    public fun voucher(): TemplateDefinition = TemplateDefinition(
        id = 1,
        fields = listOf(
            TemplateField.uint("campaign", 12),
            TemplateField.date("expires"),
            TemplateField.uint("amount", 16, 1000),
            TemplateField.uint("serial", 20),
        ),
        expires = "expires",
    )

    /** Template 2: product, expires and serial, in 6 groups. */
    @JvmStatic
    public fun activation(): TemplateDefinition = TemplateDefinition(
        id = 2,
        fields = listOf(
            TemplateField.uint("product", 16),
            TemplateField.date("expires"),
            TemplateField.uint("serial", 24),
        ),
        expires = "expires",
    )

    /** Template 3: member (32 bits) and tier (standard, silver, gold, platinum), in 5 groups. */
    @JvmStatic
    public fun member(): TemplateDefinition = TemplateDefinition(
        id = 3,
        fields = listOf(
            TemplateField.uint("member", 32),
            TemplateField.enumOf("tier", "standard", "silver", "gold", "platinum"),
        ),
    )

    /** The presets by name: voucher, activation, member. */
    @JvmStatic
    public fun byName(name: String): TemplateDefinition? = when (name) {
        "voucher" -> voucher()
        "activation" -> activation()
        "member" -> member()
        else -> null
    }
}

/**
 * Signs and verifies keys of one [TemplateDefinition]: a voucher with its campaign, expiry
 * date and amount, or an order number that should not be guessable. Keys are the same as
 * in the npm package and the other ports.
 */
public class KeyTemplate private constructor(
    public val definition: TemplateDefinition,
    private val fields: List<Field>,
    private val tagBytes: Int,
) {
    /** The number of groups of every key. */
    public val groups: Int

    private val bodyBits: Int
    private val pad: Int

    init {
        val total = fields.sumOf { it.width }
        groups = (8 + total + 8 * tagBytes + 19) / 20
        bodyBits = 20 * groups - 8 * tagBytes
        pad = bodyBits - 8 - total
    }

    private class Field(val spec: TemplateField, val width: Int, val limit: Long) {
        val name: String get() = spec.name

        fun encode(value: Any?): Long = when (spec.type) {
            FieldType.UINT -> {
                val n = toUint(name, value)
                require(n <= limit) { "$name must be an integer from 0 to $limit, got $n" }
                require(n % spec.unit == 0L) { "$name must be a multiple of ${spec.unit}, got $n" }
                n / spec.unit
            }
            FieldType.DATE -> {
                val n = days(name, value)
                if (n < 0 || n >= 1L shl spec.bits) {
                    val last = EPOCH.plusDays((1L shl spec.bits) - 1)
                    throw IllegalArgumentException("$name must be from 2020-01-01 to $last, got $value")
                }
                n
            }
            FieldType.ENUM -> {
                val i = spec.values.indexOf(value)
                require(i >= 0) { "$name must be one of ${spec.values}, got $value" }
                i.toLong()
            }
            FieldType.BOOL -> {
                require(value is Boolean) { "$name must be true or false, got $value" }
                if (value) 1 else 0
            }
        }

        /** null for an enum index past the list. */
        fun decode(stored: Long): Any? = when (spec.type) {
            FieldType.UINT -> stored * spec.unit
            FieldType.DATE -> EPOCH.plusDays(stored)
            FieldType.ENUM -> spec.values.getOrNull(stored.toInt())
            FieldType.BOOL -> stored == 1L
        }
    }

    private val options: KeyOptions
        get() = KeyOptions(case = if (definition.case == KeyCase.LOWER) KeyCase.LOWER else KeyCase.UPPER, prefix = definition.prefix)

    private fun tag(secret: ByteArray, body: BigInteger): ByteArray =
        Base32Key.hmac(secret, fixedBytes(body, bodyBits)).copyOf(tagBytes)

    /**
     * Makes a key that carries [values], one per field: an integer for a uint, a
     * [LocalDate] or `"YYYY-MM-DD"` string for a date, a string for an enum and a boolean
     * for a bool.
     */
    public fun sign(values: Map<String, Any?>, secret: ByteArray): String {
        require(secret.isNotEmpty()) { "the signing secret must not be empty" }
        for (name in values.keys) require(fields.any { it.name == name }) { "unknown field $name" }
        var body = BigInteger.valueOf(definition.id.toLong())
        for (f in fields) {
            require(values.containsKey(f.name)) { "missing field ${f.name}" }
            body = body.shiftLeft(f.width).or(BigInteger.valueOf(f.encode(values[f.name])))
        }
        body = body.shiftLeft(pad)
        if (definition.encrypt) body = feistel(secret, body, bodyBits, false)
        val key = body.shiftLeft(8 * tagBytes).or(BigInteger(1, tag(secret, body)))
        return Base32Key.fromHex(key.toString(16).padStart(5 * groups, '0'), options)
    }

    private fun unpack(body: BigInteger): Map<String, Any> {
        val id = body.shiftRight(bodyBits - 8)
        if (id.toInt() != definition.id || body.and(mask(pad)).signum() != 0) {
            throw unknownTemplate("it was not made with template ${definition.id}")
        }
        var rest = body.shiftRight(pad)
        val out = HashMap<String, Any>()
        for (f in fields.asReversed()) {
            out[f.name] = f.decode(rest.and(mask(f.width)).toLong()) ?: throw unknownTemplate("${f.name} is out of range")
            rest = rest.shiftRight(f.width)
        }
        return fields.associate { it.name to out.getValue(it.name) }
    }

    /**
     * Checks a key and returns its values: a [Long] for a uint, a [LocalDate] for a date,
     * a [String] for an enum and a [Boolean] for a bool. A mistyped key gives the usual
     * [Base32KeyException]; a key of another template gives [ErrorCode.UNKNOWN_TEMPLATE],
     * one not signed with [secret] [ErrorCode.INVALID_SIGNATURE] and one past its expiry
     * date [ErrorCode.EXPIRED].
     *
     * [today] is the date of the expiry check; null means the current UTC date (pass the
     * local date where the key is redeemed). [strict] checks the key exactly as typed,
     * without ignoring spaces, hyphens and case.
     */
    @JvmOverloads
    public fun verify(key: String, secret: ByteArray, today: LocalDate? = null, strict: Boolean = false): Map<String, Any> {
        val opts = options.copy(case = KeyCase.AUTO, normalize = !strict, groups = groups)
        val value = BigInteger(Base32Key.paddedHexInternal(key, opts), 16)
        var body = value.shiftRight(8 * tagBytes)
        if (!definition.encrypt) unpack(body)
        require(secret.isNotEmpty()) { "the signing secret must not be empty" }
        if (tagBytes > 0) {
            val got = fixedBytes(value.and(mask(8 * tagBytes)), 8 * tagBytes)
            if (!MessageDigest.isEqual(got, tag(secret, body))) {
                throw Base32KeyException(ErrorCode.INVALID_SIGNATURE, "Invalid key: the signature does not match")
            }
        }
        if (definition.encrypt) body = feistel(secret, body, bodyBits, true)
        val values = unpack(body)
        val expiresField = definition.expires
        if (expiresField != null) {
            val expires = values[expiresField] as LocalDate
            if ((today ?: LocalDate.now(ZoneOffset.UTC)).isAfter(expires)) {
                throw Base32KeyException(ErrorCode.EXPIRED, "Invalid key: it expired on $expires")
            }
        }
        return values
    }

    override fun toString(): String = "KeyTemplate(id=${definition.id}, groups=$groups)"

    public companion object {
        private val EPOCH: LocalDate = LocalDate.of(2020, 1, 1)
        private const val MAX_UINT = (1L shl 53) - 1
        private const val ROUNDS = 10
        private val FIELD_NAME = Regex("^[A-Za-z_][A-Za-z0-9_]*$")
        private val LABEL = "B32K".toByteArray(Charsets.US_ASCII)

        /** Checks a definition and returns its template. */
        @JvmStatic
        public fun define(definition: TemplateDefinition): KeyTemplate {
            val d = definition
            require(d.id in 0..255) { "id must be an integer from 0 to 255, got ${d.id}" }
            require((d.tagBytes == 0 && d.encrypt) || d.tagBytes in 4..32) {
                "tagBytes must be an integer from 4 to 32, got ${d.tagBytes}"
            }
            require(d.case != KeyCase.AUTO) { "invalid case option: auto" }
            KeyOptions(prefix = d.prefix).checkPrefix()
            require(d.fields.isNotEmpty()) { "fields must be a non-empty array" }
            val names = HashSet<String>()
            val fields = d.fields.mapIndexed { i, spec ->
                newField(spec, i).also { require(names.add(it.name)) { "field names must be unique" } }
            }
            if (d.expires != null) {
                require(fields.any { it.name == d.expires && it.spec.type == FieldType.DATE }) {
                    "expires must name a date field, got ${d.expires}"
                }
            }
            val total = fields.sumOf { it.width }
            require(total <= 256) { "the fields need $total bits, more than 256" }
            return KeyTemplate(d.copy(fields = d.fields.toList()), fields, d.tagBytes)
        }

        /** Reads a JSON definition (see SPEC.md) and calls [define]. */
        @JvmStatic
        public fun parse(json: String): KeyTemplate = define(parseDefinition(json))

        /** Reads a JSON definition (see SPEC.md). */
        @JvmStatic
        public fun parseDefinition(json: String): TemplateDefinition {
            val root = Json.parse(json) as? Map<*, *> ?: throw IllegalArgumentException("a template definition must be a JSON object")
            return definitionFromJson(root)
        }

        internal fun definitionFromJson(root: Map<*, *>): TemplateDefinition {
            fun int(m: Map<*, *>, k: String, default: Int): Int = when (val v = m[k]) {
                null -> default
                is Long -> if (v in Int.MIN_VALUE..Int.MAX_VALUE) v.toInt() else throw IllegalArgumentException("$k is out of range")
                else -> throw IllegalArgumentException("$k must be an integer, got $v")
            }
            fun str(m: Map<*, *>, k: String): String? = when (val v = m[k]) {
                null -> null
                is String -> v
                else -> throw IllegalArgumentException("$k must be a string, got $v")
            }
            val fields = (root["fields"] as? List<*> ?: throw IllegalArgumentException("fields must be a non-empty array")).mapIndexed { i, raw ->
                val m = raw as? Map<*, *> ?: throw IllegalArgumentException("fields[$i] must be an object")
                val name = str(m, "name") ?: ""
                when (val type = str(m, "type")) {
                    "uint" -> TemplateField.uint(
                        name,
                        int(m, "bits", 0),
                        (m["unit"] ?: 1L).let { it as? Long ?: throw IllegalArgumentException("$name.unit must be an integer, got $it") },
                    )
                    "date" -> TemplateField.date(name, int(m, "bits", 16))
                    "enum" -> TemplateField.enumOf(
                        name,
                        (m["values"] as? List<*> ?: emptyList<Any>()).map {
                            it as? String ?: throw IllegalArgumentException("$name.values must be 2 to 256 distinct non-empty strings")
                        },
                    )
                    "bool" -> TemplateField.bool(name)
                    else -> throw IllegalArgumentException("fields[$i].type must be uint, date, enum or bool, got \"$type\"")
                }
            }
            val case = when (val c = str(root, "case")) {
                null, "upper" -> KeyCase.UPPER
                "lower" -> KeyCase.LOWER
                else -> throw IllegalArgumentException("invalid case option: $c")
            }
            return TemplateDefinition(
                id = int(root, "id", -1),
                fields = fields,
                expires = str(root, "expires"),
                tagBytes = int(root, "tagBytes", 5),
                encrypt = root["encrypt"] as? Boolean ?: false,
                prefix = str(root, "prefix") ?: "",
                case = case,
            )
        }

        private fun newField(spec: TemplateField, i: Int): Field {
            val name = spec.name
            require(FIELD_NAME.matches(name)) { "fields[$i].name must be an identifier, got \"$name\"" }
            return when (spec.type) {
                FieldType.UINT -> {
                    require(spec.bits in 1..48) { "$name.bits must be an integer from 1 to 48, got ${spec.bits}" }
                    require(spec.unit in 1..MAX_UINT) { "$name.unit must be an integer from 1 to $MAX_UINT, got ${spec.unit}" }
                    val limit = BigInteger.ONE.shiftLeft(spec.bits).subtract(BigInteger.ONE)
                        .multiply(BigInteger.valueOf(spec.unit)).min(BigInteger.valueOf(MAX_UINT)).toLong()
                    Field(spec, spec.bits, limit)
                }
                FieldType.DATE -> {
                    require(spec.bits in 8..24) { "$name.bits must be an integer from 8 to 24, got ${spec.bits}" }
                    Field(spec, spec.bits, 0)
                }
                FieldType.ENUM -> {
                    val v = spec.values
                    require(v.size in 2..256 && v.none { it.isEmpty() } && v.toSet().size == v.size) {
                        "$name.values must be 2 to 256 distinct non-empty strings"
                    }
                    Field(spec, 32 - Integer.numberOfLeadingZeros(v.size - 1), 0)
                }
                FieldType.BOOL -> Field(spec, 1, 0)
            }
        }

        private fun toUint(name: String, value: Any?): Long {
            val n: Long? = when (value) {
                is Int -> value.toLong()
                is Long -> value
                is Short -> value.toLong()
                is Byte -> value.toLong()
                is BigInteger -> if (value.bitLength() < 64) value.toLong() else null
                is Double -> if (value >= 0 && value <= MAX_UINT && value == Math.floor(value)) value.toLong() else null
                else -> null
            }
            if (n == null || n < 0) throw IllegalArgumentException("$name must be a non-negative integer, got $value")
            return n
        }

        private fun days(name: String, value: Any?): Long {
            val d = when (value) {
                is LocalDate -> value
                is String -> try {
                    require(Regex("^\\d{4}-\\d{2}-\\d{2}$").matches(value))
                    LocalDate.parse(value)
                } catch (e: IllegalArgumentException) {
                    null
                } catch (e: DateTimeParseException) {
                    null
                }
                else -> null
            } ?: throw IllegalArgumentException("$name must be a date \"YYYY-MM-DD\", got $value")
            return d.toEpochDay() - EPOCH.toEpochDay()
        }

        private fun unknownTemplate(detail: String) = Base32KeyException(ErrorCode.UNKNOWN_TEMPLATE, "Invalid key: $detail")

        private fun mask(n: Int): BigInteger = BigInteger.ONE.shiftLeft(n).subtract(BigInteger.ONE)

        /** [x] as ceil(n / 8) big-endian bytes. */
        private fun fixedBytes(x: BigInteger, n: Int): ByteArray {
            val size = (n + 7) / 8
            val raw = x.toByteArray()
            val out = ByteArray(size)
            val copy = minOf(raw.size, size)
            System.arraycopy(raw, raw.size - copy, out, size - copy, copy)
            return out
        }

        private fun roundValue(secret: ByteArray, r: Int, x: BigInteger, xBits: Int, width: Int): BigInteger {
            val h = Base32Key.hmac(secret, LABEL, byteArrayOf(r.toByte()), fixedBytes(x, xBits))
            return BigInteger(1, h.copyOf((width + 7) / 8)).and(mask(width))
        }

        private fun feistel(secret: ByteArray, value: BigInteger, n: Int, decrypt: Boolean): BigInteger {
            val rightBits = n / 2
            val leftBits = n - rightBits
            var left = value.shiftRight(rightBits)
            var right = value.and(mask(rightBits))
            for (step in 0 until ROUNDS) {
                val r = if (decrypt) ROUNDS - 1 - step else step
                if (r % 2 == 0) {
                    left = left.xor(roundValue(secret, r, right, rightBits, leftBits))
                } else {
                    right = right.xor(roundValue(secret, r, left, leftBits, rightBits))
                }
            }
            return left.shiftLeft(rightBits).or(right)
        }

        /**
         * Checks [key] against several templates and returns the one that fits, with the
         * key's values. If none fits it throws the [ErrorCode.INVALID_SIGNATURE] error of a
         * template whose layout fits, or else [ErrorCode.UNKNOWN_TEMPLATE].
         */
        @JvmStatic
        @JvmOverloads
        public fun verifyAny(
            templates: List<KeyTemplate>,
            key: String,
            secret: ByteArray,
            today: LocalDate? = null,
            strict: Boolean = false,
        ): TemplateMatch {
            var signatureError: Base32KeyException? = null
            for (t in templates) {
                try {
                    return TemplateMatch(t, t.verify(key, secret, today, strict))
                } catch (e: Base32KeyException) {
                    when {
                        e.code == ErrorCode.INVALID_SIGNATURE -> signatureError = e
                        e.code == ErrorCode.UNKNOWN_TEMPLATE || e.code == ErrorCode.INVALID_PREFIX -> Unit
                        e.code == ErrorCode.INVALID_LENGTH && (e.message ?: "").contains(" groups, got ") -> Unit
                        else -> throw e
                    }
                }
            }
            throw signatureError ?: unknownTemplate("it matches none of the templates")
        }
    }
}
