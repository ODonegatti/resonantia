package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import org.junit.jupiter.api.Test;
import org.springframework.mock.web.MockHttpServletRequest;

import static org.assertj.core.api.Assertions.assertThat;

class ClientIpResolverTest {

    @Test
    void shouldPreferXRealIpOverSpoofedXForwardedForWhenTrusted() {
        ClientIpResolver resolver = new ClientIpResolver(propsWithTrust(true));
        MockHttpServletRequest req = new MockHttpServletRequest();
        req.setRemoteAddr("172.18.0.5");
        req.addHeader("X-Forwarded-For", "1.2.3.4, 203.0.113.10");
        req.addHeader("X-Real-IP", "203.0.113.10");

        assertThat(resolver.resolve(req)).isEqualTo("203.0.113.10");
    }

    @Test
    void shouldUseRightmostXForwardedForEntryToBlockClientSpoofing() {
        ClientIpResolver resolver = new ClientIpResolver(propsWithTrust(true));
        MockHttpServletRequest req = new MockHttpServletRequest();
        req.setRemoteAddr("172.18.0.5");
        req.addHeader("X-Forwarded-For", "9.9.9.9, 8.8.8.8, 198.51.100.42");

        assertThat(resolver.resolve(req)).isEqualTo("198.51.100.42");
    }

    @Test
    void shouldIgnoreProxyHeadersWhenTrustForwardedForIsFalse() {
        ClientIpResolver resolver = new ClientIpResolver(propsWithTrust(false));
        MockHttpServletRequest req = new MockHttpServletRequest();
        req.setRemoteAddr("10.0.0.7");
        req.addHeader("X-Real-IP", "203.0.113.10");
        req.addHeader("X-Forwarded-For", "1.2.3.4");

        assertThat(resolver.resolve(req)).isEqualTo("10.0.0.7");
    }

    private static ResonantiaProperties propsWithTrust(boolean trustForwardedFor) {
        return new ResonantiaProperties(
                new ResonantiaProperties.HealthProperties(2),
                new ResonantiaProperties.StorageProperties("/data/uploads", 20),
                new ResonantiaProperties.RedisProperties(
                        "resonantia:tracks:stream", "audio-workers", "resonantia:tracks:dlq",
                        86_400, 86_400, 3_600
                ),
                new ResonantiaProperties.SseProperties(300_000, 15_000),
                new ResonantiaProperties.RateLimitProperties(true, 5, 30, 60, trustForwardedFor),
                new ResonantiaProperties.LeaderboardProperties(20, 100, 60),
                new ResonantiaProperties.RunsProperties(16_384)
        );
    }
}
