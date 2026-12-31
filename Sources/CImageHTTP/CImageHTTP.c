#include "CImageHTTP.h"
#include <curl/curl.h>
#include <dispatch/dispatch.h>

// Only explicit, per-document HTTP requests use the macOS system library.
// HTTPS stays on URLSession with the platform's full transport protections.
typedef struct {
    void *context;
    bool (*receive)(void *, const void *, size_t);
    bool (*cancelled)(void *);
    size_t remaining;
} Transfer;

static size_t append(char *bytes, size_t size, size_t n, void *data) {
    Transfer *t = data;
    if (!size || n > t->remaining / size || t->cancelled(t->context)) return 0;
    size_t count = n * size;
    if (!t->receive(t->context, bytes, count)) return 0;
    t->remaining -= count;
    return count;
}

static int progress(void *data, curl_off_t total, curl_off_t now, curl_off_t up, curl_off_t sent) {
    Transfer *t = data;
    return t->cancelled(t->context);
}

static CURLcode initialized;
static void initialize(void *unused) { initialized = curl_global_init(CURL_GLOBAL_DEFAULT); }

bool leaf_image_http(const char *url, size_t limit, void *context,
                     bool (*receive)(void *, const void *, size_t),
                     bool (*cancelled)(void *)) {
    static dispatch_once_t once;
    dispatch_once_f(&once, NULL, initialize);
    if (initialized != CURLE_OK || cancelled(context)) return false;
    CURL *handle = curl_easy_init();
    if (!handle) return false;
    Transfer transfer = {context, receive, cancelled, limit};
    long status = 0;
    // No redirects, ambient credentials, cookie store, referrer or proxy
    // inherited from the launching shell. Fail closed on unsupported options.
    bool ok = curl_easy_setopt(handle, CURLOPT_URL, url) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_PROTOCOLS_STR, "http") == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_FOLLOWLOCATION, 0L) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_DISALLOW_USERNAME_IN_URL, 1L) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_PROXY, "") == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_NOSIGNAL, 1L) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_CONNECTTIMEOUT, 6L) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_TIMEOUT, 12L) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_MAXFILESIZE_LARGE, (curl_off_t)limit) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_WRITEFUNCTION, append) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_WRITEDATA, &transfer) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_XFERINFOFUNCTION, progress) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_XFERINFODATA, &transfer) == CURLE_OK &&
        curl_easy_setopt(handle, CURLOPT_NOPROGRESS, 0L) == CURLE_OK &&
        curl_easy_perform(handle) == CURLE_OK &&
        curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, &status) == CURLE_OK &&
        status == 200 && !cancelled(context);
    curl_easy_cleanup(handle);
    return ok;
}
