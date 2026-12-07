package com.odonegatti.resonantia.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

public record ImportTikTokRequest(
        @NotBlank(message = "Informe um link público de vídeo do TikTok")
        @Size(max = 512, message = "O link do TikTok não pode exceder 512 caracteres")
        String url,
        @Size(max = 160, message = "O título não pode exceder 160 caracteres")
        String title,
        @Size(max = 160, message = "O artista não pode exceder 160 caracteres")
        String artist
) {
}
