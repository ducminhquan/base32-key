package io.github.ducminhquan.base32key

import java.io.File
import java.time.LocalDate
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The shared test vectors of the repository (test-vectors.json). */
class VectorsTest {
    @Suppress("UNCHECKED_CAST")
    private val v: Map<String, Any?> = Json.parse(
        File(System.getProperty("base32key.vectors") ?: "../test-vectors.json").readText(),
    ) as Map<String, Any?>

    @Suppress("UNCHECKED_CAST")
    private fun list(name: String): List<Map<String, Any?>> = v.getValue(name) as List<Map<String, Any?>>

    private fun ints(x: Any?): List<Int> = (x as List<*>).map { (it as Long).toInt() }

    private fun case(name: Any?): KeyCase = when (name) {
        "lower" -> KeyCase.LOWER
        "auto" -> KeyCase.AUTO
        else -> KeyCase.UPPER
    }

    private fun options(m: Map<*, *>?): KeyOptions {
        if (m == null) return KeyOptions.DEFAULT
        return KeyOptions(
            grouped = m["grouped"] as? Boolean ?: true,
            checked = m["checked"] as? Boolean ?: true,
            case = case(m["case"]),
            prefix = m["prefix"] as? String ?: "",
            groups = (m["groups"] as? Long)?.toInt() ?: 0,
        )
    }

    private fun secret(m: Map<String, Any?>) = (m["secret"] as String).toByteArray()

    @Test
    fun valid() {
        val layouts = mapOf(
            "grouped" to KeyOptions(),
            "ungrouped" to KeyOptions(grouped = false),
            "groupedUnchecked" to KeyOptions(checked = false),
            "ungroupedUnchecked" to KeyOptions(grouped = false, checked = false),
        )
        for (entry in list("valid")) {
            val hex = entry["hex"] as String
            for ((caseName, keyCase) in listOf("upper" to KeyCase.UPPER, "lower" to KeyCase.LOWER)) {
                @Suppress("UNCHECKED_CAST")
                val keys = entry[caseName] as Map<String, String>
                for ((layout, key) in keys) {
                    val o = layouts.getValue(layout).copy(case = keyCase)
                    assertEquals(key, Base32Key.fromHex(hex, o), "$hex $caseName $layout")
                    assertEquals(hex.trimStart('0').ifEmpty { "0" }, Base32Key.toHex(key, o), key)
                    assertTrue(Base32Key.validate(key, o).valid, key)
                }
            }
        }
    }

    @Test
    fun invalid() {
        for (entry in list("invalid")) {
            val key = entry["key"] as String
            val res = Base32Key.validate(key)
            assertFalse(res.valid, key)
            assertEquals(entry["code"], res.code?.name, key)
            assertEquals(ints(entry["invalidGroups"]), res.invalidGroups, key)
            val e = assertFailsWith<Base32KeyException>(key) { Base32Key.toHex(key) }
            assertEquals(entry["code"], e.code.name)
            assertEquals(ints(entry["invalidGroups"]), e.invalidGroups)
        }
    }

    @Test
    fun bytes() {
        for (entry in list("bytes")) {
            val data = Hex.decode(entry["hex"] as String)
            val key = entry["withLength"] as String
            assertEquals(key, Base32Key.fromBytes(data, withLength = true))
            assertContentEquals(data, Base32Key.toBytes(key, withLength = true))
        }
    }

    @Test
    fun signed() {
        for (entry in list("signed")) {
            val payload = Hex.decode(entry["payloadHex"] as String)
            val tagBytes = (entry["tagBytes"] as Long).toInt()
            val o = KeyOptions(prefix = entry["prefix"] as? String ?: "", case = case(entry["case"]))
            val key = entry["key"] as String
            assertEquals(key, Base32Key.signKey(payload, secret(entry), tagBytes, o))
            assertContentEquals(payload, Base32Key.verifyKey(key, secret(entry), tagBytes, o))
        }
        for (entry in list("invalidSigned")) {
            val e = assertFailsWith<Base32KeyException> {
                Base32Key.verifyKey(entry["key"] as String, secret(entry), (entry["tagBytes"] as Long).toInt())
            }
            assertEquals(entry["code"], e.code.name)
        }
    }

    @Test
    fun prefixed() {
        for (entry in list("prefixed")) {
            val o = KeyOptions(prefix = entry["prefix"] as String)
            assertEquals(entry["key"], Base32Key.fromHex(entry["hex"] as String, o))
            assertEquals(entry["hex"], Base32Key.toHex(entry["key"] as String, o))
        }
        for (entry in list("invalidPrefixed")) {
            val o = KeyOptions(prefix = entry["prefix"] as String)
            val e = assertFailsWith<Base32KeyException> { Base32Key.toHex(entry["key"] as String, o) }
            assertEquals(entry["code"], e.code.name)
            assertEquals(entry["code"], Base32Key.validate(entry["key"] as String, o).code?.name)
        }
    }

    @Test
    fun normalized() {
        for (entry in list("normalized")) {
            val o = KeyOptions(
                grouped = entry["grouped"] as? Boolean ?: true,
                case = case(entry["case"]),
                prefix = entry["prefix"] as? String ?: "",
                normalize = true,
            )
            assertEquals(entry["hex"], Base32Key.toHex(entry["input"] as String, o), entry["input"] as String)
        }
    }

    @Test
    fun groupCount() {
        for (entry in list("groupCount")) {
            val key = entry["key"] as String
            val res = Base32Key.validate(key, KeyOptions(groups = (entry["groups"] as Long).toInt()))
            assertEquals(entry["valid"], res.valid, key)
            assertEquals(ints(entry["invalidGroups"]), res.invalidGroups, key)
            assertEquals(entry["code"], res.code?.name, key)
        }
    }

    @Test
    fun autoCase() {
        val o = KeyOptions(case = KeyCase.AUTO)
        for (entry in list("autoCase")) {
            val key = entry["key"] as String
            if (entry["hex"] != null) {
                assertEquals(entry["hex"], Base32Key.toHex(key, o), key)
            } else {
                val e = assertFailsWith<Base32KeyException>(key) { Base32Key.toHex(key, o) }
                assertEquals(entry["code"], e.code.name, key)
                assertEquals(ints(entry["invalidGroups"]), e.invalidGroups, key)
            }
        }
    }

    @Test
    fun formatted() {
        for (entry in list("formatted")) {
            val input = entry["input"] as String
            assertEquals(entry["output"], Base32Key.formatInput(input, options(entry["options"] as Map<*, *>)), input)
        }
    }

    @Test
    fun suggestions() {
        for (entry in list("suggestions")) {
            val input = entry["input"] as String
            val m = entry["options"] as Map<*, *>
            val limit = (m["limit"] as? Long)?.toInt() ?: 5
            assertEquals(entry["suggestions"], Base32Key.suggest(input, options(m), limit), input)
        }
    }

    private fun expected(values: Map<*, *>): Map<String, Any> = values.entries.associate { (k, x) ->
        k as String to (x as Any)
    }

    private fun normalize(values: Map<String, Any>): Map<String, Any> =
        values.mapValues { (_, x) -> if (x is LocalDate) x.toString() else x }

    @Test
    fun templates() {
        for (entry in list("templates")) {
            val t = KeyTemplate.define(KeyTemplate.definitionFromJson(entry["definition"] as Map<*, *>))
            val values = expected(entry["values"] as Map<*, *>)
            val key = entry["key"] as String
            assertEquals(key, t.sign(values, secret(entry)))
            assertEquals(t.groups, (if (t.definition.prefix.isEmpty()) key else key.removePrefix("${t.definition.prefix}-")).split("-").size)
            assertEquals(values, normalize(t.verify(key, secret(entry), LocalDate.of(2020, 1, 1))), key)
        }
        for (entry in list("invalidTemplates")) {
            val t = KeyTemplate.define(KeyTemplate.definitionFromJson(entry["definition"] as Map<*, *>))
            val today = (entry["today"] as? String)?.let(LocalDate::parse)
            val key = entry["key"] as String
            val e = assertFailsWith<Base32KeyException>(key) { t.verify(key, secret(entry), today) }
            assertEquals(entry["code"], e.code.name, key)
        }
    }
}
