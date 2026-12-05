package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.stereotype.Component;

@Component
public class ClientIpResolver {

    private static final int MAX_IP_LENGTH = 64;
    private final ResonantiaProperties properties;

    public ClientIpResolver(ResonantiaProperties properties) {
        this.properties = properties;
    }

    public String resolve(HttpServletRequest request) {
        if (properties.rateLimit().trustForwardedFor()) {
            // Prioriza X-Real-IP definido pelo Nginx ($remote_addr), imune a spoofing do cliente.
            String realIp = sanitizeIp(request.getHeader("X-Real-IP"));
            if (realIp != null) {
                return realIp;
            }
            // Em X-Forwarded-For, o proxy confiável (Nginx) anexa o IP real à DIREITA.
            // Ler o último item evita bypass via header forjado à esquerda pelo cliente.
            String forwarded = request.getHeader("X-Forwarded-For");
            if (forwarded != null && !forwarded.isBlank()) {
                String[] parts = forwarded.split(",");
                for (int i = parts.length - 1; i >= 0; i--) {
                    String candidate = sanitizeIp(parts[i]);
                    if (candidate != null) {
                        return candidate;
                    }
                }
            }
        }
        String remoteAddr = sanitizeIp(request.getRemoteAddr());
        return remoteAddr != null ? remoteAddr : "unknown";
    }

    private static String sanitizeIp(String raw) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        String trimmed = raw.trim();
        StringBuilder cleaned = new StringBuilder(Math.min(trimmed.length(), MAX_IP_LENGTH));
        for (int i = 0; i < trimmed.length() && cleaned.length() < MAX_IP_LENGTH; i++) {
            char c = trimmed.charAt(i);
            if ((c >= '0' && c <= '9')
                    || (c >= 'a' && c <= 'f')
                    || (c >= 'A' && c <= 'F')
                    || c == '.' || c == ':' || c == '-') {
                cleaned.append(c);
            }
        }
        return cleaned.isEmpty() ? null : cleaned.toString();
    }
}
