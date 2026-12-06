package io.github.ducminhquan.base32key

/** The letter case of a key. */
public enum class KeyCase {
    /** The uppercase alphabet `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` (the default). */
    UPPER,

    /** The lowercase alphabet `abcdefghijkmnpqrstuvwxyz23456789`. */
    LOWER,

    /**
     * Decoding only: try the uppercase alphabet, then the lowercase one, and keep the
     * one whose check digits match. Keys are encoded in uppercase.
     */
    AUTO,
}

/**
 * Options of the key format. [KeyOptions.DEFAULT] is grouped, checked and uppercase.
 *
 * From Kotlin, use named arguments or `copy`; from Java, chain the `with` methods:
 * `KeyOptions.DEFAULT.withPrefix("LC").withNormalize(true)`.
 */
public data class KeyOptions @JvmOverloads constructor(
    /** Split the key into groups of 4 digits (5 with the check digit), joined by hyphens. */
    val grouped: Boolean = true,
    /** Add a check digit to every group (to the whole key when not grouped). */
    val checked: Boolean = true,
    /** The alphabet. [KeyCase.AUTO] only applies when decoding. */
    val case: KeyCase = KeyCase.UPPER,
    /** Letters and digits put in front of the key, as in `LC-222ET-3ZZGN`, and required when decoding. */
    val prefix: String = "",
    /** Decoding only: ignore spaces and hyphens and fold the case, so `lc 222et 3zzgn` reads as `LC-222ET-3ZZGN`. */
    val normalize: Boolean = false,
    /**
     * Decoding only, grouped keys: the exact number of groups a key must have. Missing or
     * extra groups give [ErrorCode.INVALID_LENGTH]. 0 means any number. [Base32Key.formatInput]
     * keeps at most this many groups.
     */
    val groups: Int = 0,
) {
    public fun withGrouped(grouped: Boolean): KeyOptions = copy(grouped = grouped)

    public fun withChecked(checked: Boolean): KeyOptions = copy(checked = checked)

    public fun withCase(case: KeyCase): KeyOptions = copy(case = case)

    public fun withPrefix(prefix: String): KeyOptions = copy(prefix = prefix)

    public fun withNormalize(normalize: Boolean): KeyOptions = copy(normalize = normalize)

    public fun withGroups(groups: Int): KeyOptions = copy(groups = groups)

    internal val alphabet: String get() = if (case == KeyCase.LOWER) Base32Key.LOWER else Base32Key.UPPER

    internal val groupSize: Int get() = if (checked) 5 else 4

    internal fun checkPrefix() {
        require(PREFIX.matches(prefix)) { "prefix must contain only letters and digits, got \"$prefix\"" }
    }

    internal fun checkGroups() {
        require(groups >= 0) { "groups must not be negative, got $groups" }
        require(groups == 0 || grouped) { "the groups option requires grouped keys" }
    }

    public companion object {
        /** Grouped, checked, uppercase keys. */
        @JvmField
        public val DEFAULT: KeyOptions = KeyOptions()

        private val PREFIX = Regex("^[A-Za-z0-9]*$")
    }
}

/** Error codes, the same as in the npm package and the other ports. */
public enum class ErrorCode {
    INVALID_HEX,
    INVALID_CHARACTER,
    INVALID_LENGTH,
    CHECKSUM_MISMATCH,
    INVALID_PREFIX,
    INVALID_SIGNATURE,
    GENERATION_FAILED,
    UNKNOWN_TEMPLATE,
    EXPIRED,
}

/**
 * Thrown for an invalid key or value. [invalidGroups] holds 0-based group indexes, so a
 * form can point at the group that has a typo. Wrong options throw [IllegalArgumentException]
 * instead (this class extends it).
 */
public class Base32KeyException(
    public val code: ErrorCode,
    message: String,
    public val invalidGroups: List<Int> = emptyList(),
) : IllegalArgumentException(message)

/** The outcome of [Base32Key.validate]. [code] is null for a valid key. */
public data class ValidationResult(
    val valid: Boolean,
    val invalidGroups: List<Int>,
    val code: ErrorCode?,
)
