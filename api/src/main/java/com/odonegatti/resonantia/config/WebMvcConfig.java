package com.odonegatti.resonantia.config;

import com.odonegatti.resonantia.ratelimit.ClientIpResolver;
import com.odonegatti.resonantia.ratelimit.RateLimitInterceptor;
import com.odonegatti.resonantia.ratelimit.RedisRateLimiter;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

@Configuration
public class WebMvcConfig implements WebMvcConfigurer {

    private final ObjectProvider<ClientIpResolver> clientIpResolverProvider;
    private final ObjectProvider<RedisRateLimiter> redisRateLimiterProvider;

    public WebMvcConfig(
            ObjectProvider<ClientIpResolver> clientIpResolverProvider,
            ObjectProvider<RedisRateLimiter> redisRateLimiterProvider
    ) {
        this.clientIpResolverProvider = clientIpResolverProvider;
        this.redisRateLimiterProvider = redisRateLimiterProvider;
    }

    @Override
    public void addInterceptors(InterceptorRegistry registry) {
        ClientIpResolver ipResolver = clientIpResolverProvider.getIfAvailable();
        RedisRateLimiter rateLimiter = redisRateLimiterProvider.getIfAvailable();
        if (ipResolver != null && rateLimiter != null) {
            registry.addInterceptor(new RateLimitInterceptor(ipResolver, rateLimiter))
                    .addPathPatterns("/api/**");
        }
    }
}
