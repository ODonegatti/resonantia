package com.odonegatti.resonantia.dto;

import jakarta.validation.constraints.Size;

public record AdminRejectRequest(
        @Size(max = 255) String reason,
        Boolean blockHash
) {
}
