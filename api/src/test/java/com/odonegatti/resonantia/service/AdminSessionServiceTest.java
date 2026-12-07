package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.AdminAuthProperties;
import com.odonegatti.resonantia.exception.AdminUnauthorizedException;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.mock.web.MockHttpServletRequest;

import java.time.Duration;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class AdminSessionServiceTest {

    @Mock
    private StringRedisTemplate redisTemplate;

    @Mock
    private ValueOperations<String, String> valueOps;

    @Test
    void shouldLoginVerifyPbkdf2HashAndAuthenticateViaCookie() {
        String encodedHash = AdminSessionService.hashPasswordPbkdf2("CathedralSecret!99");
        AdminAuthProperties props = new AdminAuthProperties(
                "admin",
                "",
                encodedHash,
                28_800,
                "RESONANTIA_ADMIN_SID",
                false,
                5
        );
        AdminSessionService service = new AdminSessionService(props, redisTemplate);
        when(redisTemplate.opsForValue()).thenReturn(valueOps);

        AdminSessionService.IssuedSession issued = service.login("admin", "CathedralSecret!99");
        assertThat(issued.username()).isEqualTo("admin");
        assertThat(issued.rawToken()).hasSizeGreaterThanOrEqualTo(32);

        ArgumentCaptor<String> keyCaptor = ArgumentCaptor.forClass(String.class);
        verify(valueOps).set(keyCaptor.capture(), eq("admin"), eq(Duration.ofSeconds(28_800)));
        String storedKey = keyCaptor.getValue();
        assertThat(storedKey).startsWith("resonantia:admin:session:");
        assertThat(storedKey).doesNotContain(issued.rawToken());

        MockHttpServletRequest req = new MockHttpServletRequest();
        req.setCookies(new jakarta.servlet.http.Cookie("RESONANTIA_ADMIN_SID", issued.rawToken()));
        when(valueOps.get(storedKey)).thenReturn("admin");

        assertThat(service.isAdminRequest(req)).isTrue();
        assertThat(service.requireAdmin(req).username()).isEqualTo("admin");

        service.logout(req);
        verify(redisTemplate).delete(storedKey);
    }

    @Test
    void shouldFailClosedWhenUnconfiguredOrInvalidCredentials() {
        AdminAuthProperties unconfigured = new AdminAuthProperties(
                "admin", "", "", 28_800, "RESONANTIA_ADMIN_SID", false, 5
        );
        AdminSessionService unconfiguredService = new AdminSessionService(unconfigured, redisTemplate);
        assertThatThrownBy(() -> unconfiguredService.login("admin", ""))
                .isInstanceOf(AdminUnauthorizedException.class);

        AdminAuthProperties configured = new AdminAuthProperties(
                "admin", "TopSecret#2026", "", 28_800, "RESONANTIA_ADMIN_SID", false, 5
        );
        AdminSessionService service = new AdminSessionService(configured, redisTemplate);
        assertThatThrownBy(() -> service.login("admin", "wrong-pass"))
                .isInstanceOf(AdminUnauthorizedException.class);
        assertThatThrownBy(() -> service.login("other-user", "TopSecret#2026"))
                .isInstanceOf(AdminUnauthorizedException.class);

        MockHttpServletRequest anon = new MockHttpServletRequest();
        assertThat(service.isAdminRequest(anon)).isFalse();
        assertThatThrownBy(() -> service.requireAdmin(anon))
                .isInstanceOf(AdminUnauthorizedException.class);
    }
}
