package com.ajiputra.fake_gps

/**
 * Where the update manifest lives.
 *
 * This is the single point of change when the app moves to another host. The updater
 * reads [MANIFEST_URL] on every cold start and whenever the operator taps "Periksa
 * pembaruan"; the JSON at that address decides whether the app is blocked.
 *
 * Expected JSON shape — the parser is deliberately lenient, see [UpdateChecker]:
 * ```json
 * {
 *   "versionCode": 3,
 *   "versionName": "1.2.0",
 *   "apkUrl": "https://example.com/SiteRoute-1.2.0.apk",
 *   "sha256": "9f2c...e41a",
 *   "notes": "Perbaikan freeze di ColorOS.",
 *   "force": true,
 *   "minVersionCode": 3
 * }
 * ```
 */
object UpdateConfig {

    /**
     * The manifest address.
     *
     * Placeholder on purpose: point this at the real file before shipping a build that
     * is meant to be updated. While it is left as-is the fetch fails against DNS and the
     * forced-update gate stays open (see `UpdateChecker.FAIL_OPEN`), so the app remains
     * usable rather than bricking itself on a URL that does not exist yet.
     */
    const val MANIFEST_URL: String = "https://raw.githubusercontent.com/ajiputra001/SiteRute/main/update.json"

    /**
     * Hosts tried in order until one answers.
     *
     * `raw.githubusercontent.com` is unreachable from some mobile networks — measured on
     * the operator's device: map tiles loaded normally while the manifest fetch received
     * zero bytes. A single hard-coded host therefore silently disables the entire update
     * channel for those users, which is exactly what happened.
     *
     * Order is freshness-first: raw and Pages serve the branch directly, while jsDelivr is
     * an edge cache that can lag by hours and is therefore last.
     */
    val MANIFEST_MIRRORS: List<String> = listOf(
        // The Contents API is first because raw.githubusercontent.com's Fastly edge
        // ignores query strings when caching and holds update.json for 5 minutes
        // (`cache-control: max-age=300`). A release published moments ago would be
        // invisible to anyone opening the app inside that window. The API is fresh
        // (60 s edge, rate-limited 60/h/IP unauthenticated); if it is throttled the
        // fetch simply falls through to the raw URL below.
        "https://api.github.com/repos/ajiputra001/SiteRute/contents/update.json?ref=main",
        MANIFEST_URL,
        "https://ajiputra001.github.io/SiteRute/update.json",
        "https://cdn.jsdelivr.net/gh/ajiputra001/SiteRute@main/update.json",
    )

    /** How long a manifest response is trusted before it is fetched again. */
    const val CACHE_TTL_MS: Long = 10 * 60 * 1000L

    /** Abort a stalled download after this long without progress. */
    const val CONNECT_TIMEOUT_MS: Int = 15_000
    const val READ_TIMEOUT_MS: Int = 30_000
}
