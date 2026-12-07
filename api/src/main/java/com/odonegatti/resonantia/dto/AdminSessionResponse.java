package com.odonegatti.resonantia.dto;

public record AdminSessionResponse(
        boolean authenticated,
        String username
) {
}
