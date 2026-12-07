package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.config.AdminAuthProperties;
import com.odonegatti.resonantia.exception.AdminUnauthorizedException;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.service.AdminSessionService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.util.Optional;

import static org.hamcrest.Matchers.containsString;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = AdminAuthController.class)
@Import(GlobalExceptionHandler.class)
class AdminAuthControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private AdminSessionService adminSessionService;

    @MockitoBean
    private AdminAuthProperties adminAuthProperties;

    @Test
    void shouldLoginAndIssueHttpOnlySameSiteCookie() throws Exception {
        when(adminAuthProperties.cookieName()).thenReturn("RESONANTIA_ADMIN_SID");
        when(adminAuthProperties.cookieSecure()).thenReturn(false);
        when(adminAuthProperties.sessionTtlSeconds()).thenReturn(28_800L);
        when(adminSessionService.login("admin", "secret"))
                .thenReturn(new AdminSessionService.IssuedSession("admin", "tok-123"));

        mockMvc.perform(post("/api/admin/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"username":"admin","password":"secret"}
                                """))
                .andExpect(status().isOk())
                .andExpect(header().string("Set-Cookie", containsString("RESONANTIA_ADMIN_SID=tok-123")))
                .andExpect(header().string("Set-Cookie", containsString("HttpOnly")))
                .andExpect(header().string("Set-Cookie", containsString("SameSite=Strict")))
                .andExpect(jsonPath("$.authenticated").value(true))
                .andExpect(jsonPath("$.username").value("admin"));
    }

    @Test
    void shouldRejectInvalidLoginAndReportSessionAndLogout() throws Exception {
        when(adminSessionService.login("admin", "bad"))
                .thenThrow(new AdminUnauthorizedException("Credenciais de administrador inválidas."));

        mockMvc.perform(post("/api/admin/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"username":"admin","password":"bad"}
                                """))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.status").value(401));

        when(adminSessionService.authenticate(any())).thenReturn(Optional.empty());
        mockMvc.perform(get("/api/admin/auth/session"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.authenticated").value(false));

        when(adminAuthProperties.cookieName()).thenReturn("RESONANTIA_ADMIN_SID");
        when(adminAuthProperties.cookieSecure()).thenReturn(false);
        mockMvc.perform(post("/api/admin/auth/logout"))
                .andExpect(status().isOk())
                .andExpect(header().string("Set-Cookie", containsString("Max-Age=0")))
                .andExpect(jsonPath("$.authenticated").value(false));
        verify(adminSessionService).logout(any());
    }
}
