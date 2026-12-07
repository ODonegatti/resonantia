package com.odonegatti.resonantia.config;

import java.util.Locale;
import java.util.UUID;

public final class RedisKeys {

    private RedisKeys() {
    }

    public static String chartCacheKey(String sha256) {
        return "resonantia:chart:" + sha256.trim().toLowerCase(Locale.ROOT);
    }

    public static String jobSnapshotKey(UUID jobId) {
        return "resonantia:job:" + jobId;
    }

    public static String jobEventsChannel(UUID jobId) {
        return "resonantia:jobs:" + jobId + ":events";
    }

    public static String leaderboardZsetKey(String sha256) {
        return "resonantia:leaderboard:" + sha256.trim().toLowerCase(Locale.ROOT);
    }

    public static String leaderboardMetaKey(String sha256) {
        return "resonantia:leaderboard:" + sha256.trim().toLowerCase(Locale.ROOT) + ":meta";
    }

    public static String leaderboardWarmedKey(String sha256) {
        return "resonantia:leaderboard:" + sha256.trim().toLowerCase(Locale.ROOT) + ":warmed";
    }

    public static String rateLimitKey(String scope, String clientIp, long bucket) {
        return "resonantia:ratelimit:" + scope + ":" + clientIp + ":" + bucket;
    }

    public static String adminSessionKey(String tokenSha256) {
        return "resonantia:admin:session:" + tokenSha256.trim().toLowerCase(Locale.ROOT);
    }

    public static String pendingChartKey(String sha256) {
        return "resonantia:pending-chart:" + sha256.trim().toLowerCase(Locale.ROOT);
    }

    public static String cdrAliasKey(String rawSha256) {
        return "resonantia:cdr:alias:" + rawSha256.trim().toLowerCase(Locale.ROOT);
    }
}
