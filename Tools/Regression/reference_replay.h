#ifndef TA_SWIFT_REFERENCE_REPLAY_H
#define TA_SWIFT_REFERENCE_REPLAY_H

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "C reference failed: %s\n", #condition); return EXIT_FAILURE; \
} } while (0)

#define CHECK(call) REQUIRE((call) == TA_SUCCESS)

typedef struct {
    const char *name;
    int option_count;
    int (*replay)(int count, double data[6][count], int extra, int unstable, char **options);
} ReplayRegistration;

static void print_real(double value)
{
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    printf(" %016" PRIx64, bits);
}

#include "stream_registration.inc"

#endif
