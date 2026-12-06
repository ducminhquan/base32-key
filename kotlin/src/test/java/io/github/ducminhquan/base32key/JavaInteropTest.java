package io.github.ducminhquan.base32key;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.junit.jupiter.api.Test;

/** The API as Java code sees it. */
class JavaInteropTest {
    private final byte[] secret = "s3cret".getBytes(StandardCharsets.UTF_8);

    @Test
    void codec() {
        assertEquals("222ET-3ZZGN", Base32Key.fromHex("c0ffee"));
        KeyOptions options = KeyOptions.DEFAULT.withPrefix("LC").withNormalize(true);
        assertEquals("c0ffee", Base32Key.toHex("lc 222et 3zzgn", options));
        ValidationResult result = Base32Key.validate("222ET-3ZZGX");
        assertEquals(ErrorCode.CHECKSUM_MISMATCH, result.getCode());
        assertEquals(List.of(1), result.getInvalidGroups());
        Base32KeyException e = assertThrows(Base32KeyException.class, () -> Base32Key.toHex("222ET-3ZZGX"));
        assertEquals(List.of(1), e.getInvalidGroups());
        assertEquals("222ET-3ZZ", Base32Key.formatInput("222et3zz"));
        assertEquals(List.of("222ET-3ZZGN"), Base32Key.suggest("222TE-3ZZGN"));
        String key = Base32Key.generateKey(4, KeyOptions.DEFAULT, 100, null, k -> !k.contains("666"));
        assertTrue(Base32Key.validate(key).getValid());
    }

    @Test
    void signed() {
        byte[] payload = {0, 42};
        String key = Base32Key.signKey(payload, secret);
        assertArrayEquals(payload, Base32Key.verifyKey(key, secret));
    }

    @Test
    void templates() {
        KeyTemplate voucher = KeyTemplate.define(Presets.voucher().withPrefix("LC"));
        Map<String, Object> values = new HashMap<>();
        values.put("campaign", 12);
        values.put("expires", LocalDate.of(2026, 12, 31));
        values.put("amount", 50000);
        values.put("serial", 1);
        String key = voucher.sign(values, secret);
        assertEquals("LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ", key);
        Map<String, Object> out = voucher.verify(key, secret, LocalDate.of(2026, 12, 1));
        assertEquals(50000L, out.get("amount"));
        TemplateMatch match = KeyTemplate.verifyAny(List.of(voucher), key, secret, LocalDate.of(2026, 12, 1));
        assertEquals(1, match.getTemplate().getDefinition().getId());
    }
}
