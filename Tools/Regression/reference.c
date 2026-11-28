/* Development-only access to the pinned harness's corpus and C stream. */
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#include "ta_libc.h"
#include "fuzz_data.h"

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "C reference failed: %s\n", #condition); return EXIT_FAILURE; \
} } while (0)

#define CHECK(call) REQUIRE((call) == TA_SUCCESS)

int compare_ema(const double *input, int count, int period, unsigned int stabilization, int extra);

int compare_macd(const double *input, int count, int fast, int slow, int signal,
                 unsigned int stabilization, int extra);

int compare_cdldoji(int count, double data[6][count], int warmup,
                    TA_RangeType range_type, int period, double factor);

int print_metadata(const char *name);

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

int main(int argc, char **argv)
{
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
            REQUIRE(argc == 7 + entry->option_count);
            CHECK(TA_Initialize());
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
    } else if (strcmp(argv[1], "EMA") == 0) {
        REQUIRE(argc == 8);
        int result = compare_ema(data[3], count, atoi(argv[5]), (unsigned int)atoi(argv[6]), atoi(argv[7]));
        free(data);
        return result;
    } else if (strcmp(argv[1], "MACD") == 0) {
        REQUIRE(argc == 10);
        int result = compare_macd(data[3], count, atoi(argv[5]), atoi(argv[6]), atoi(argv[7]),
                                  (unsigned int)atoi(argv[8]), atoi(argv[9]));
        free(data);
        return result;
    } else if (strcmp(argv[1], "CDLDOJI") == 0 && argc == 9) {
        int status = compare_cdldoji(count, data, atoi(argv[5]), (TA_RangeType)atoi(argv[6]),
                                     atoi(argv[7]), strtod(argv[8], NULL));
        free(data);
        return status;
    } else {
        REQUIRE(strcmp(argv[1], "SMA") == 0 && argc == 7);
        int period = atoi(argv[5]);
        int warmup = atoi(argv[6]);
        REQUIRE(period > 0 && warmup >= period && warmup < count);
        double *close = data[3];
        double *fill = calloc((size_t)count, sizeof(*fill));
        REQUIRE(fill);
        int begin, produced;
        TA_SMA_Stream *stream;
        TA_SMA_Stream *filled;
        double value;
        CHECK(TA_Initialize());
        CHECK(TA_SMA_Open(&stream, close, warmup, period, &value));
        CHECK(TA_SMA_OpenAndFill(&filled, close, count, period, &begin, &produced, fill));
        REQUIRE(begin == period - 1 && produced == count - begin);
        printf("%d %d %a\n", begin, produced, value);
        for (int i = 0; i < count; ++i) {
            if (i < warmup) {
                printf("%a %a\n", close[i], i < begin ? 0.0 : fill[i - begin]);
            } else {
                double peek, forming, update;
                CHECK(TA_SMA_Peek(stream, close[i], &peek));
                CHECK(TA_SMA_Peek(stream, close[i - 1], &forming));
                CHECK(TA_SMA_Update(stream, close[i], &update));
                printf("%a %a %a %a %a\n", close[i], fill[i - begin], peek, forming, update);
            }
        }
        CHECK(TA_SMA_Close(filled));
        CHECK(TA_SMA_Close(stream));
        CHECK(TA_Shutdown());
        free(fill);
    }
    free(data);
    return EXIT_SUCCESS;
}
