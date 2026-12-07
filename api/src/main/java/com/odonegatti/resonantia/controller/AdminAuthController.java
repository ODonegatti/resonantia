package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.config.AdminAuthProperties;
import com.odonegatti.resonantia.dto.AdminLoginRequest;
import com.odonegatti.resonantia.dto.AdminSessionResponse;
import com.odonegatti.resonantia.ratelimit.RateLimitScope;
import com.odonegatti.resonantia.ratelimit.RateLimited;
import com.odonegatti.resonantia.service.AdminSessionService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import org.springframework.http.HttpHeaders;
import org.springframework.http.ResponseCookie;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.time.Duration;

@RestController
@RequestMapping("/api/admin/auth")
public class AdminAuthController {

    private final AdminSessionService adminSessionService;
    private final AdminAuthProperties adminAuthProperties;

    public AdminAuthController(
            AdminSessionService adminSessionService,
            AdminAuthProperties adminAuthProperties
    ) {
        this.adminSessionService = adminSessionService;
        this.adminAuthProperties = adminAuthProperties;
    }

    @RateLimited(RateLimitScope.ADMIN_LOGIN)
    @PostMapping("/login")
    public ResponseEntity<AdminSessionResponse> login(@Valid @RequestBody AdminLoginRequest request) {
        AdminSessionService.IssuedSession issued = adminSessionService.login(request.username(), request.password());
        ResponseCookie cookie = ResponseCookie.from(adminAuthProperties.cookieName(), issued.rawToken())
                .httpOnly(true)
                .secure(adminAuthProperties.cookieSecure())
                .sameSite("Strict")
                .path("/api")
                .maxAge(Duration.ofSeconds(adminAuthProperties.sessionTtlSeconds()))
                .build();
        return ResponseEntity.ok()
                .header(HttpHeaders.SET_COOKIE, cookie.toString())
                .body(new AdminSessionResponse(true, issued.username()));
    }

    @GetMapping("/session")
    public ResponseEntity<AdminSessionResponse> session(HttpServletRequest request) {
        return adminSessionService.authenticate(request)
                .map(s -> ResponseEntity.ok(new AdminSessionResponse(true, s.username())))
                .orElseGet(() -> ResponseEntity.ok(new AdminSessionResponse(false, null)));
    }

    @PostMapping("/logout")
    public ResponseEntity<AdminSessionResponse> logout(HttpServletRequest request) {
        adminSessionService.logout(request);
        ResponseCookie clearCookie = ResponseCookie.from(adminAuthProperties.cookieName(), "")
                .httpOnly(true)
                .secure(adminAuthProperties.cookieSecure())
                .sameSite("Strict")
                .path("/api")
                .maxAge(Duration.ZERO)
                .build();
        return ResponseEntity.ok()
                .header(HttpHeaders.SET_COOKIE, clearCookie.toString())
                .body(new AdminSessionResponse(false, null));
    }
}
