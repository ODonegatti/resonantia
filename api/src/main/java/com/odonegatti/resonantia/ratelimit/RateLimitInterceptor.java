package com.odonegatti.resonantia.ratelimit;

import com.odonegatti.resonantia.exception.RateLimitExceededException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.web.method.HandlerMethod;
import org.springframework.web.servlet.HandlerInterceptor;

public class RateLimitInterceptor implements HandlerInterceptor {

    private final ClientIpResolver clientIpResolver;
    private final RedisRateLimiter rateLimiter;

    public RateLimitInterceptor(ClientIpResolver clientIpResolver, RedisRateLimiter rateLimiter) {
        this.clientIpResolver = clientIpResolver;
        this.rateLimiter = rateLimiter;
    }

    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response, Object handler) {
        if (!(handler instanceof HandlerMethod handlerMethod)) {
            return true;
        }
        RateLimited annotation = handlerMethod.getMethodAnnotation(RateLimited.class);
        if (annotation == null) {
            return true;
        }

        RateLimitScope scope = annotation.value();
        String clientIp = clientIpResolver.resolve(request);
        RedisRateLimiter.RateLimitDecision decision = rateLimiter.check(scope, clientIp);

        response.setHeader("X-RateLimit-Limit", String.valueOf(decision.limit()));
        response.setHeader("X-RateLimit-Remaining", String.valueOf(decision.remaining()));
        response.setHeader("X-RateLimit-Reset", String.valueOf(decision.resetEpochSeconds()));

        if (!decision.allowed()) {
            throw new RateLimitExceededException(
                    scope.keySegment(),
                    decision.limit(),
                    decision.retryAfterSeconds(),
                    decision.resetEpochSeconds()
            );
        }
        return true;
    }
}
