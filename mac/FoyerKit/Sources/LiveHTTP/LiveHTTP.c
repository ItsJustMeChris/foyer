#include "LiveHTTP.h"
#include <curl/curl.h>
#include <errno.h>
#include <pthread.h>
#include <unistd.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLcode initialized;
static void setup(void) { initialized = curl_global_init(CURL_GLOBAL_DEFAULT); }

struct transfer {
    int fd;
    size_t remaining;
    bool tooLarge;
    bool (^cancelled)(void);
};

// libcurl passes decoded bytes. Stop at the limit even for compressed or
// chunked feeds, without depending on the server sending a Content-Length.
static size_t receive(char *bytes, size_t size, size_t count, void *context) {
    struct transfer *t = context;
    const size_t length = size * count;
    if (t->cancelled()) return 0;
    if (length > t->remaining) { t->tooLarge = true; return 0; }
    size_t offset = 0;
    while (offset < length) {
        ssize_t n = write(t->fd, bytes + offset, length - offset);
        if (n == -1 && errno == EINTR) continue;
        if (n <= 0) return 0;
        offset += (size_t)n;
    }
    t->remaining -= length;
    return length;
}

static int progress(void *context, curl_off_t a, curl_off_t b, curl_off_t c, curl_off_t d) {
    return ((struct transfer *)context)->cancelled();
}

TVHTTPResult TVHTTPGet(const char *url, int fd, size_t limit,
                       bool (^cancelled)(void), long *status) {
    pthread_once(&once, setup);
    if (initialized != CURLE_OK) return TVHTTPNetwork;
    CURL *handle = curl_easy_init();
    if (!handle) return TVHTTPNetwork;
    struct transfer state = {fd, limit, false, cancelled};
    CURLcode code = CURLE_FAILED_INIT;
    // No command-line arguments, cookie jar, credentials in logs or custom TLS policy.
#define SET(option, value) if (curl_easy_setopt(handle, option, value) != CURLE_OK) goto cleanup
    SET(CURLOPT_PROTOCOLS_STR, "http,https");
    SET(CURLOPT_REDIR_PROTOCOLS_STR, "http,https");
    SET(CURLOPT_DISALLOW_USERNAME_IN_URL, 1L);
    SET(CURLOPT_URL, url);
    SET(CURLOPT_FOLLOWLOCATION, 1L);
    SET(CURLOPT_MAXREDIRS, 5L);
    SET(CURLOPT_ACCEPT_ENCODING, "");
    SET(CURLOPT_USERAGENT, "Foyer/0.1");
    SET(CURLOPT_NOSIGNAL, 1L);
    SET(CURLOPT_CONNECTTIMEOUT, 15L);
    SET(CURLOPT_TIMEOUT, 120L);
    SET(CURLOPT_LOW_SPEED_LIMIT, 1L);
    SET(CURLOPT_LOW_SPEED_TIME, 25L);
    SET(CURLOPT_WRITEFUNCTION, receive);
    SET(CURLOPT_WRITEDATA, &state);
    SET(CURLOPT_NOPROGRESS, 0L);
    SET(CURLOPT_XFERINFOFUNCTION, progress);
    SET(CURLOPT_XFERINFODATA, &state);
#undef SET
    code = curl_easy_perform(handle);
    curl_easy_getinfo(handle, CURLINFO_RESPONSE_CODE, status);
cleanup:
    curl_easy_cleanup(handle);
    if (state.tooLarge) return TVHTTPSize;
    switch (code) {
        case CURLE_OK: return TVHTTPDone;
        case CURLE_COULDNT_RESOLVE_HOST: return TVHTTPDNS;
        case CURLE_OPERATION_TIMEDOUT: return TVHTTPTimeout;
        case CURLE_SSL_CONNECT_ERROR:
        case CURLE_PEER_FAILED_VERIFICATION: return TVHTTPTLS;
        default: return TVHTTPNetwork;
    }
}
