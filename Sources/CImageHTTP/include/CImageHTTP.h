#include <stddef.h>
#include <stdbool.h>

// Synchronous. Both callbacks run on the caller's worker thread.
bool leaf_image_http(const char *url, size_t limit, void *context,
                     bool (*receive)(void *, const void *, size_t),
                     bool (*cancelled)(void *));
