package io.github.ducminhquan.base32key

import java.time.LocalDate
import java.util.Random
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class ExtrasTest {
    private val secret = "s3cret".toByteArray()

    @Test
    fun errorMessages() {
        val one = assertFailsWith<Base32KeyException> { Base32Key.toHex("222ET-3ZZGX") }
        assertEquals("Invalid key: group 2 has a check digit that does not match", one.message)
        val two = assertFailsWith<Base32KeyException> { Base32Key.toHex("222EX-3ZZGX") }
        assertEquals("Invalid key: groups 1, 2 have a check digit that does not match", two.message)
        val count = assertFailsWith<Base32KeyException> { Base32Key.toHex("222ET", KeyOptions(groups = 2)) }
        assertEquals("Invalid key: expected 2 groups, got 1", count.message)
        assertEquals(listOf(1), count.invalidGroups)
        val prefix = assertFailsWith<Base32KeyException> { Base32Key.toHex("222ET-3ZZGN", KeyOptions(prefix = "LC")) }
        assertEquals(ErrorCode.INVALID_PREFIX, prefix.code)
        assertEquals(ErrorCode.INVALID_HEX, assertFailsWith<Base32KeyException> { Base32Key.fromHex("xyz") }.code)
    }

    @Test
    fun versionMatchesGradle() {
        assertEquals(System.getProperty("base32key.version"), Base32Key.VERSION)
    }

    @Test
    fun readmeExamples() {
        assertEquals("2224C-229ZN", Base32Key.fromBytes(byteArrayOf(0, 0xff.toByte()), withLength = true))
        assertEquals("222BA-22222-22BCC-8255N-DK73S", Base32Key.signKey(byteArrayOf(0, 0, 1, 42), secret))
        assertEquals("c0ffee", Base32Key.toHex("lc 222et 3zzgn", KeyOptions(prefix = "LC", normalize = true, case = KeyCase.AUTO, groups = 2)))
    }

    @Test
    fun badOptions() {
        assertFailsWith<IllegalArgumentException> { Base32Key.fromHex("ff", KeyOptions(prefix = "L-C")) }
        assertFailsWith<IllegalArgumentException> { Base32Key.toHex("222ET", KeyOptions(groups = -1)) }
        assertFailsWith<IllegalArgumentException> { Base32Key.toHex("222ET", KeyOptions(grouped = false, groups = 1)) }
        assertFailsWith<IllegalArgumentException> { Base32Key.fromBytes(ByteArray(0)) }
        assertFailsWith<IllegalArgumentException> { Base32Key.signKey(byteArrayOf(1), ByteArray(0)) }
        assertFailsWith<IllegalArgumentException> { Base32Key.signKey(byteArrayOf(1), secret, tagBytes = 3) }
    }

    @Test
    fun hexAndBytes() {
        assertEquals("222ET-3ZZGN", Base32Key.fromHex("0xC0FFEE"))
        assertEquals("c0ffee", Base32Key.toHex("lc 222et 3zzgn", KeyOptions(prefix = "LC", normalize = true)))
        val data = byteArrayOf(0, 0, 1, 2)
        val key = Base32Key.fromBytes(data)
        assertContentEquals(data, Base32Key.toBytes(key, 4))
        assertContentEquals(byteArrayOf(1, 2), Base32Key.toBytes(key))
        assertEquals(ErrorCode.INVALID_LENGTH, assertFailsWith<Base32KeyException> { Base32Key.toBytes(key, 1) }.code)
        val withLength = Base32Key.fromBytes(data, withLength = true)
        assertContentEquals(data, Base32Key.toBytes(withLength, withLength = true))
        val cut = withLength.substringBeforeLast("-")
        assertEquals(ErrorCode.INVALID_LENGTH, assertFailsWith<Base32KeyException> { Base32Key.toBytes(cut, withLength = true) }.code)
    }

    @Test
    fun generate() {
        val key = Base32Key.generateKey()
        assertTrue(Regex("^([2-9A-HJ-NP-Z]{5}-){3}[2-9A-HJ-NP-Z]{5}$").matches(key), key)
        assertTrue(Base32Key.validate(key).valid)
        val seeded = Base32Key.generateKey(groups = 2, options = KeyOptions(prefix = "LC", case = KeyCase.LOWER), random = Random(1))
        assertEquals(seeded, Base32Key.generateKey(groups = 2, options = KeyOptions(prefix = "LC", case = KeyCase.LOWER), random = Random(1)))
        assertTrue(seeded.startsWith("LC-"))
        assertTrue(Base32Key.validate(seeded, KeyOptions(prefix = "LC", case = KeyCase.LOWER)).valid)
        val seen = HashSet<String>()
        repeat(50) { seen.add(Base32Key.generateKey(groups = 1, filter = { it !in seen })) }
        assertEquals(50, seen.size)
        val e = assertFailsWith<Base32KeyException> { Base32Key.generateKey(maxAttempts = 3, filter = { false }) }
        assertEquals(ErrorCode.GENERATION_FAILED, e.code)
    }

    @Test
    fun signAndVerify() {
        val payload = byteArrayOf(0, 42)
        val key = Base32Key.signKey(payload, secret, options = KeyOptions(prefix = "LC"))
        assertContentEquals(payload, Base32Key.verifyKey(key, secret, options = KeyOptions(prefix = "LC")))
        val loose = key.lowercase().replace("-", " ")
        assertContentEquals(payload, Base32Key.verifyKey(loose, secret, options = KeyOptions(prefix = "LC", normalize = true, case = KeyCase.AUTO)))
        val e = assertFailsWith<Base32KeyException> { Base32Key.verifyKey(key, "other".toByteArray(), options = KeyOptions(prefix = "LC")) }
        assertEquals(ErrorCode.INVALID_SIGNATURE, e.code)
    }

    @Test
    fun formatAndSuggest() {
        assertEquals("LC-222ET-3Z", Base32Key.formatInput("lc222et3z", KeyOptions(prefix = "LC")))
        assertEquals("L", Base32Key.formatInput("l", KeyOptions(prefix = "LC")))
        assertEquals(listOf("222ET-3ZZGN"), Base32Key.suggest("222TE-3ZZGN"))
        assertEquals(emptyList(), Base32Key.suggest("222ET-3ZZGN"))
    }

    @Test
    fun templateRoundTrip() {
        val voucher = KeyTemplate.define(Presets.voucher().withPrefix("LC"))
        assertEquals(6, voucher.groups)
        val values = mapOf("campaign" to 12, "expires" to LocalDate.of(2026, 12, 31), "amount" to 50000L, "serial" to 1)
        val key = voucher.sign(values, secret)
        assertEquals("LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ", key)
        val out = voucher.verify(key.lowercase(), secret, LocalDate.of(2026, 12, 31))
        assertEquals(mapOf("campaign" to 12L, "expires" to LocalDate.of(2026, 12, 31), "amount" to 50000L, "serial" to 1L), out)
        assertEquals(listOf("campaign", "expires", "amount", "serial"), out.keys.toList())
        val expired = assertFailsWith<Base32KeyException> { voucher.verify(key, secret, LocalDate.of(2027, 1, 1)) }
        assertEquals(ErrorCode.EXPIRED, expired.code)
        assertFailsWith<Base32KeyException> { voucher.verify(key.lowercase(), secret, LocalDate.of(2026, 1, 1), strict = true) }

        val member = KeyTemplate.define(Presets.member().withEncrypt(true).withTagBytes(0))
        val a = member.sign(mapOf("member" to 1, "tier" to "gold"), secret)
        val b = member.sign(mapOf("member" to 2, "tier" to "gold"), secret)
        assertNotEquals(a.substring(0, 5), b.substring(0, 5))
        assertEquals(mapOf("member" to 2L, "tier" to "gold"), member.verify(b, secret))

        val activation = KeyTemplate.define(Presets.activation())
        val match = KeyTemplate.verifyAny(listOf(member, activation, voucher), key, secret, LocalDate.of(2026, 1, 1))
        assertEquals(voucher, match.template)
        val none = assertFailsWith<Base32KeyException> {
            KeyTemplate.verifyAny(listOf(member, activation), key, secret, LocalDate.of(2026, 1, 1))
        }
        assertEquals(ErrorCode.UNKNOWN_TEMPLATE, none.code)
    }

    @Test
    fun templateErrors() {
        val voucher = KeyTemplate.define(Presets.voucher())
        val good = mapOf("campaign" to 1, "expires" to "2026-12-31", "amount" to 1000, "serial" to 1)
        assertFailsWith<IllegalArgumentException> { voucher.sign(good + ("amount" to 1500), secret) }
        assertFailsWith<IllegalArgumentException> { voucher.sign(good + ("campaign" to 4096), secret) }
        assertFailsWith<IllegalArgumentException> { voucher.sign(good + ("expires" to "2019-12-31"), secret) }
        assertFailsWith<IllegalArgumentException> { voucher.sign(good + ("expires" to "31/12/2026"), secret) }
        assertFailsWith<IllegalArgumentException> { voucher.sign(good + ("extra" to 1), secret) }
        assertFailsWith<IllegalArgumentException> { voucher.sign(good - "serial", secret) }
        assertFailsWith<IllegalArgumentException> { KeyTemplate.define(Presets.voucher().withTagBytes(0)) }
        assertFailsWith<IllegalArgumentException> { KeyTemplate.define(Presets.voucher().withExpires("serial")) }
        assertFailsWith<IllegalArgumentException> {
            KeyTemplate.define(TemplateDefinition(1, listOf(TemplateField.uint("a", 1), TemplateField.uint("a", 1))))
        }
        assertFailsWith<IllegalArgumentException> {
            KeyTemplate.define(TemplateDefinition(1, List(6) { TemplateField.uint("f$it", 48) }))
        }
    }

    @Test
    fun parseJson() {
        val t = KeyTemplate.parse(
            """
            {
              "id": 7,
              "fields": [
                { "name": "shop", "type": "enum", "values": ["FPT Shop", "Long Châu"] },
                { "name": "vip", "type": "bool" },
                { "name": "until", "type": "date", "bits": 14 },
                { "name": "points", "type": "uint", "bits": 10, "unit": 100 }
              ],
              "expires": "until",
              "prefix": "LC",
              "case": "lower"
            }
            """.trimIndent(),
        )
        val key = t.sign(mapOf("shop" to "Long Châu", "vip" to true, "until" to "2030-01-01", "points" to 2500), secret)
        assertTrue(key.startsWith("LC-") && key.substring(3) == key.substring(3).lowercase(), key)
        assertEquals(
            mapOf("shop" to "Long Châu", "vip" to true, "until" to LocalDate.of(2030, 1, 1), "points" to 2500L),
            t.verify(key, secret, LocalDate.of(2029, 1, 1)),
        )
        assertFailsWith<IllegalArgumentException> { KeyTemplate.parse("""{"id": 1, "fields": [{"name": "x", "type": "float"}]}""") }
        assertFailsWith<IllegalArgumentException> { KeyTemplate.parse("""{"id": 1, "fields": [""") }
    }
}
