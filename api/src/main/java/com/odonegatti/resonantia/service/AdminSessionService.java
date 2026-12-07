package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.AdminAuthProperties;
import com.odonegatti.resonantia.config.RedisKeys;
import com.odonegatti.resonantia.exception.AdminUnauthorizedException;
import jakarta.servlet.http.Cookie;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Optional;

@Service
public class AdminSessionService {

    private static final Logger log = LoggerFactory.getLogger(AdminSessionService.class);
    private static final SecureRandom SECURE_RANDOM = new SecureRandom();
    private static final int TOKEN_BYTE_LENGTH = 32;
    private static final int PBKDF2_ITERATIONS = 120_000;
    private static final int PBKDF2_KEY_BITS = 256;
    private static final String PBKDF2_PREFIX = "pbkdf2$";

    private final AdminAuthProperties properties;
    private final StringRedisTemplate redisTemplate;

    public AdminSessionService(AdminAuthProperties properties, StringRedisTemplate redisTemplate) {
        this.properties = properties;
        this.redisTemplate = redisTemplate;
    }

    public record IssuedSession(String username, String rawToken) {
    }

    public record AdminSession(String username) {
    }

    public IssuedSession login(String username, String rawPassword) {
        if (!isConfigured()) {
            throw new AdminUnauthorizedException("Acesso administrativo não configurado neste ambiente.");
        }
        if (username == null || rawPassword == null || rawPassword.isBlank()) {
            throw new AdminUnauthorizedException("Usuário ou senha inválidos.");
        }
        String expectedUser = properties.username().trim();
        if (!constantTimeEqualsUtf8(expectedUser, username.trim()) || !verifyPassword(rawPassword)) {
            throw new AdminUnauthorizedException("Usuário ou senha inválidos.");
        }

        byte[] tokenBytes = new byte[TOKEN_BYTE_LENGTH];
        SECURE_RANDOM.nextBytes(tokenBytes);
        String rawToken = Base64.getUrlEncoder().withoutPadding().encodeToString(tokenBytes);
        String sessionKey = RedisKeys.adminSessionKey(sha256Hex(rawToken));

        try {
            redisTemplate.opsForValue().set(
                    sessionKey,
                    expectedUser,
                    Duration.ofSeconds(properties.sessionTtlSeconds())
            );
        } catch (DataAccessException ex) {
            log.error("Failed to store admin session in Redis: {}", ex.getMessage());
            throw new AdminUnauthorizedException("Sessão administrativa indisponível no momento.");
        }

        return new IssuedSession(expectedUser, rawToken);
    }

    public Optional<AdminSession> authenticate(HttpServletRequest request) {
        if (request == null || !isConfigured()) {
            return Optional.empty();
        }
        String rawToken = extractToken(request);
        if (rawToken == null || rawToken.isBlank()) {
            return Optional.empty();
        }
        String sessionKey = RedisKeys.adminSessionKey(sha256Hex(rawToken));
        try {
            String storedUser = redisTemplate.opsForValue().get(sessionKey);
            if (storedUser == null || storedUser.isBlank()) {
                return Optional.empty();
            }
            return Optional.of(new AdminSession(storedUser));
        } catch (DataAccessException ex) {
            log.warn("Redis unavailable during admin session verification: {}", ex.getMessage());
            return Optional.empty();
        }
    }

    public boolean isAdminRequest(HttpServletRequest request) {
        return authenticate(request).isPresent();
    }

    public AdminSession requireAdmin(HttpServletRequest request) {
        return authenticate(request)
                .orElseThrow(() -> new AdminUnauthorizedException("Autenticação de administrador necessária."));
    }

    public void logout(HttpServletRequest request) {
        String rawToken = extractToken(request);
        if (rawToken == null || rawToken.isBlank()) {
            return;
        }
        try {
            redisTemplate.delete(RedisKeys.adminSessionKey(sha256Hex(rawToken)));
        } catch (DataAccessException ex) {
            log.warn("Failed to delete admin session in Redis: {}", ex.getMessage());
        }
    }

    public boolean isConfigured() {
        return hasText(properties.passwordHash()) || hasText(properties.password());
    }

    public static String hashPasswordPbkdf2(String rawPassword) {
        byte[] salt = new byte[16];
        SECURE_RANDOM.nextBytes(salt);
        byte[] derived = pbkdf2(rawPassword.toCharArray(), salt, PBKDF2_ITERATIONS, PBKDF2_KEY_BITS);
        return PBKDF2_PREFIX
                + PBKDF2_ITERATIONS
                + "$"
                + Base64.getEncoder().encodeToString(salt)
                + "$"
                + Base64.getEncoder().encodeToString(derived);
    }

    private boolean verifyPassword(String rawPassword) {
        String configuredHash = properties.passwordHash() != null ? properties.passwordHash().trim() : "";
        if (!configuredHash.isEmpty()) {
            return verifyPbkdf2Hash(rawPassword, configuredHash);
        }
        String configuredPlain = properties.password() != null ? properties.password() : "";
        return !configuredPlain.isBlank() && constantTimeEqualsUtf8(configuredPlain, rawPassword);
    }

    private static boolean verifyPbkdf2Hash(String rawPassword, String encodedHash) {
        if (!encodedHash.startsWith(PBKDF2_PREFIX)) {
            return false;
        }
        String[] parts = encodedHash.split("\\$");
        if (parts.length != 4) {
            return false;
        }
        try {
            int iterations = Integer.parseInt(parts[1]);
            if (iterations < 10_000 || iterations > 1_000_000) {
                return false;
            }
            byte[] salt = Base64.getDecoder().decode(parts[2]);
            byte[] expected = Base64.getDecoder().decode(parts[3]);
            byte[] actual = pbkdf2(rawPassword.toCharArray(), salt, iterations, expected.length * 8);
            return MessageDigest.isEqual(expected, actual);
        } catch (IllegalArgumentException ex) {
            return false;
        }
    }

    private static byte[] pbkdf2(char[] password, byte[] salt, int iterations, int keyBits) {
        try {
            PBEKeySpec spec = new PBEKeySpec(password, salt, iterations, keyBits);
            SecretKeyFactory factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256");
            return factory.generateSecret(spec).getEncoded();
        } catch (GeneralSecurityException ex) {
            throw new IllegalStateException("PBKDF2WithHmacSHA256 unavailable", ex);
        }
    }

    private String extractToken(HttpServletRequest request) {
        if (request == null) {
            return null;
        }
        String headerToken = request.getHeader("X-Admin-Session");
        if (hasText(headerToken)) {
            return headerToken.trim();
        }
        Cookie[] cookies = request.getCookies();
        if (cookies != null) {
            String expectedName = properties.cookieName();
            for (Cookie cookie : cookies) {
                if (expectedName.equals(cookie.getName()) && hasText(cookie.getValue())) {
                    return cookie.getValue().trim();
                }
            }
        }
        return null;
    }

    private static boolean constantTimeEqualsUtf8(String expected, String actual) {
        byte[] a = sha256Bytes(expected.getBytes(StandardCharsets.UTF_8));
        byte[] b = sha256Bytes(actual.getBytes(StandardCharsets.UTF_8));
        return MessageDigest.isEqual(a, b);
    }

    private static String sha256Hex(String input) {
        return HexFormat.of().formatHex(sha256Bytes(input.getBytes(StandardCharsets.UTF_8)));
    }

    private static byte[] sha256Bytes(byte[] input) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(input);
        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException("SHA-256 unavailable", ex);
        }
    }

    private static boolean hasText(String val) {
        return val != null && !val.isBlank();
    }
}
