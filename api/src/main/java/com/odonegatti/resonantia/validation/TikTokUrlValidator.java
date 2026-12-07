package com.odonegatti.resonantia.validation;

import java.net.URI;
import java.net.URISyntaxException;
import java.util.Locale;
import java.util.Set;

public final class TikTokUrlValidator {

    public static final int MAX_URL_LENGTH = 512;

    private static final Set<String> ALLOWED_HOSTS = Set.of(
            "tiktok.com",
            "www.tiktok.com",
            "m.tiktok.com",
            "vm.tiktok.com",
            "vt.tiktok.com"
    );

    private TikTokUrlValidator() {
    }

    public static String normalizeAndValidate(String rawUrl) {
        if (rawUrl == null || rawUrl.isBlank()) {
            throw new IllegalArgumentException("Informe um link público de vídeo do TikTok.");
        }
        String trimmed = rawUrl.trim();
        if (trimmed.length() > MAX_URL_LENGTH) {
            throw new IllegalArgumentException("O link do TikTok excede o limite de " + MAX_URL_LENGTH + " caracteres.");
        }
        for (int i = 0; i < trimmed.length(); i++) {
            char ch = trimmed.charAt(i);
            if (ch < 32 || Character.isWhitespace(ch)) {
                throw new IllegalArgumentException("O link do TikTok contém caracteres inválidos.");
            }
        }

        URI uri;
        try {
            uri = new URI(trimmed);
        } catch (URISyntaxException ex) {
            throw new IllegalArgumentException("Formato de URL inválido para o TikTok.");
        }

        String scheme = uri.getScheme();
        if (scheme == null || !"https".equalsIgnoreCase(scheme)) {
            throw new IllegalArgumentException("Apenas links HTTPS oficiais do TikTok são permitidos.");
        }
        if (uri.getRawUserInfo() != null) {
            throw new IllegalArgumentException("Credenciais na URL não são permitidas.");
        }
        int port = uri.getPort();
        if (port != -1 && port != 443) {
            throw new IllegalArgumentException("Apenas a porta HTTPS padrão (443) é permitida.");
        }

        String host = uri.getHost();
        if (host == null || host.isBlank()) {
            throw new IllegalArgumentException("URL do TikTok sem domínio válido.");
        }
        String normalizedHost = host.toLowerCase(Locale.ROOT);
        while (normalizedHost.endsWith(".")) {
            normalizedHost = normalizedHost.substring(0, normalizedHost.length() - 1);
        }
        if (!ALLOWED_HOSTS.contains(normalizedHost)) {
            throw new IllegalArgumentException(
                    "Domínio não suportado. Use um link oficial do TikTok (tiktok.com, vm.tiktok.com ou vt.tiktok.com)."
            );
        }

        String path = uri.getRawPath();
        if (path == null || path.isBlank() || "/".equals(path)) {
            throw new IllegalArgumentException("Informe o link completo de um vídeo específico do TikTok.");
        }

        return trimmed;
    }
}
