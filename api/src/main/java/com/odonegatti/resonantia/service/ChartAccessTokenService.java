package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ModerationProperties;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Clock;
import java.util.Base64;

@Service
public class ChartAccessTokenService {

    private static final String HMAC_ALG = "HmacSHA256";
    private final byte[] secretBytes;
    private final long ttlSeconds;
    private final Clock clock;

    @Autowired
    public ChartAccessTokenService(ModerationProperties properties) {
        this(properties, Clock.systemUTC());
    }

    ChartAccessTokenService(ModerationProperties properties, Clock clock) {
        this.ttlSeconds = properties != null && properties.chartAccessTtlSeconds() > 0
                ? properties.chartAccessTtlSeconds()
                : 7_200L;
        this.clock = clock;

        String configured = properties != null && properties.chartAccessSecret() != null
                ? properties.chartAccessSecret().trim()
                : "";
        if (!configured.isEmpty()) {
            this.secretBytes = configured.getBytes(StandardCharsets.UTF_8);
        } else {
            byte[] ephemeral = new byte[32];
            new SecureRandom().nextBytes(ephemeral);
            this.secretBytes = ephemeral;
        }
    }

    public String issueToken(String rawSha256) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        long exp = clock.instant().getEpochSecond() + ttlSeconds;
        String payload = sha256 + "." + exp;
        String sig = sign(payload);
        return exp + "." + sig;
    }

    public boolean isValid(String rawSha256, String token) {
        if (token == null || token.isBlank()) {
            return false;
        }
        String sha256;
        try {
            sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        } catch (IllegalArgumentException ex) {
            return false;
        }
        String[] parts = token.trim().split("\\.");
        if (parts.length != 2) {
            return false;
        }
        long exp;
        try {
            exp = Long.parseLong(parts[0]);
        } catch (NumberFormatException ex) {
            return false;
        }
        if (clock.instant().getEpochSecond() > exp) {
            return false;
        }
        String expectedSig = sign(sha256 + "." + exp);
        return MessageDigest.isEqual(
                expectedSig.getBytes(StandardCharsets.UTF_8),
                parts[1].getBytes(StandardCharsets.UTF_8)
        );
    }

    private String sign(String payload) {
        try {
            Mac mac = Mac.getInstance(HMAC_ALG);
            mac.init(new SecretKeySpec(secretBytes, HMAC_ALG));
            byte[] raw = mac.doFinal(payload.getBytes(StandardCharsets.UTF_8));
            return Base64.getUrlEncoder().withoutPadding().encodeToString(raw);
        } catch (GeneralSecurityException ex) {
            throw new IllegalStateException("HmacSHA256 unavailable", ex);
        }
    }
}
