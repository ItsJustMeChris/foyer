#pragma once
#include <stdbool.h>
#include <stddef.h>

// Synchronous, bounded GET for plain HTTP Live TV feeds. The caller owns fd.
typedef enum {
    TVHTTPDone, TVHTTPNetwork, TVHTTPSize, TVHTTPTimeout, TVHTTPDNS, TVHTTPTLS
} TVHTTPResult;

TVHTTPResult TVHTTPGet(const char *url, int fd, size_t limit,
                       bool (^cancelled)(void), long *status);
