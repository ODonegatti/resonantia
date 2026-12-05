package com.odonegatti.resonantia.validation;

import java.util.Locale;
import java.util.regex.Pattern;

public final class Sha256Validator {

    private static final Pattern SHA256_PATTERN = Pattern.compile("^[0-9a-f]{64}$");

    private Sha256Validator() {
    }

    public static String normalizeAndValidate(String rawSha256) {
        if (rawSha256 == null) {
            throw new IllegalArgumentException("sha256 must not be null");
        }
        String normalized = rawSha256.trim().toLowerCase(Locale.ROOT);
        if (!SHA256_PATTERN.matcher(normalized).matches()) {
            throw new IllegalArgumentException("sha256 must be a valid 64-character hexadecimal string");
        }
        return normalized;
    }
}
