/* Development-only access to the pinned harness's corpus and C stream. */
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#include "ta_libc.h"
#include "fuzz_data.h"

#include "reference_replay.h"

int print_catalog(void);

int print_metadata(const char *name);

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "catalog") == 0)
        return print_catalog();
    if (argc == 3 && strcmp(argv[1], "metadata") == 0)
        return print_metadata(argv[2]);
    REQUIRE(argc >= 5);
    int shape = atoi(argv[2]);
    int seed = atoi(argv[3]);
    int count = atoi(argv[4]);
    REQUIRE(shape >= 0 && shape < FUZZ_NSHAPES && count > 0 && count <= 100000);
    double (*data)[count] = calloc(6, sizeof(*data));
    REQUIRE(data);
    fuzz_gen(shape, seed, count, data[0], data[1], data[2], data[3], data[4], data[5]);

    for (size_t i = 0; i < sizeof(stream_registration) / sizeof(*stream_registration); ++i) {
        const ReplayRegistration *entry = &stream_registration[i];
        if (strcmp(argv[1], entry->name) == 0) {
            const int settings = 7 + entry->option_count;
            REQUIRE(argc == settings || argc == settings + 3);
            CHECK(TA_Initialize());
            if (argc == settings + 3) {
                CHECK(TA_SetCandleSettings(TA_BodyDoji, (TA_RangeType)atoi(argv[settings]),
                                           atoi(argv[settings + 1]), strtod(argv[settings + 2], NULL)));
            }
            int status = entry->replay(count, data, atoi(argv[5]), atoi(argv[6]), argv + 7);
            CHECK(TA_Shutdown());
            free(data);
            return status;
        }
    }

    if (strcmp(argv[1], "hash") == 0) {
        unsigned long long hash = fuzz_hash_init();
        for (int i = 0; i < 6; ++i)
            hash = fuzz_hash_bytes(hash, data[i], sizeof(*data));
        printf("%016llx\n", fuzz_hash_fin(hash));
    } else {
        REQUIRE(0 && "unknown replay identifier");
    }
    free(data);
    return EXIT_SUCCESS;
}
