/* Public C observations for MACD's Swift regression replay. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ta_libc.h"

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "C MACD reference failed: %s\n", #condition); return EXIT_FAILURE; \
} } while (0)
#define CHECK(call) REQUIRE((call) == TA_SUCCESS)
#define SERIES(output) (output)[0], (output)[1], (output)[2]
#define POINT(output) &(output)[0], &(output)[1], &(output)[2]

static void print_point(const double point[3])
{
    printf(" %a %a %a", point[0], point[1], point[2]);
}

int compare_macd(const double *input, int count, int fast, int slow, int signal,
                 unsigned int stabilization, int extra)
{
    double (*batch)[count] = calloc(3, sizeof(*batch));
    double (*ranged)[count] = calloc(3, sizeof(*ranged));
    double (*fill)[count] = calloc(3, sizeof(*fill));
    REQUIRE(batch && ranged && fill);
    CHECK(TA_Initialize());
    CHECK(TA_SetUnstablePeriod(TA_FUNC_UNST_EMA, stabilization));

    int lookback = TA_MACD_Lookback(fast, slow, signal);
    REQUIRE(lookback >= 0);
    int begin, produced, rangeBegin, rangeProduced;
    int start = lookback + 7 < count ? lookback + 7 : count - 1;
    CHECK(TA_MACD(0, count - 1, input, fast, slow, signal, &begin, &produced, SERIES(batch)));
    CHECK(TA_MACD(start, count - 1, input, fast, slow, signal, &rangeBegin, &rangeProduced, SERIES(ranged)));

    int shortCount = lookback < count ? lookback : count;
    TA_MACD_Stream *shortStream = NULL;
    double ignored[3];
    int offset, size;
    REQUIRE(TA_MACD_Open(&shortStream, input, shortCount, fast, slow, signal, POINT(ignored))
            == TA_INSUFFICIENT_HISTORY && shortStream == NULL);
    REQUIRE(TA_MACD_OpenAndFill(&shortStream, input, shortCount, fast, slow, signal, &offset, &size, SERIES(fill))
            == TA_INSUFFICIENT_HISTORY && shortStream == NULL);

    int warmup = lookback + 1 + extra < count ? lookback + 1 + extra : count;
    TA_MACD_Stream *stream = NULL, *filled = NULL;
    double initial[3] = {0};
    if (produced > 0) {
        double value[3];
        CHECK(TA_MACD_Open(&stream, input, warmup, fast, slow, signal, POINT(initial)));
        CHECK(TA_MACD_Value(stream, POINT(value)));
        REQUIRE(memcmp(initial, value, sizeof(value)) == 0);
        CHECK(TA_MACD_OutRange(stream, &offset, &size));
        REQUIRE(offset == begin && size == warmup - begin);
        CHECK(TA_MACD_OpenAndFill(&filled, input, count, fast, slow, signal, &offset, &size, SERIES(fill)));
        REQUIRE(offset == begin && size == produced);
        CHECK(TA_MACD_OutRange(filled, &offset, &size));
        REQUIRE(offset == begin && size == produced);
        CHECK(TA_MACD_Value(filled, POINT(value)));
        for (int i = 0; i < 3; ++i) {
            REQUIRE(memcmp(batch[i], fill[i], (size_t)produced * sizeof(double)) == 0);
            REQUIRE(memcmp(&value[i], &fill[i][produced - 1], sizeof(double)) == 0);
        }
    }

    printf("%d %d %d %d %d %d %d", lookback, begin, produced, start, rangeBegin, rangeProduced, warmup);
    print_point(initial);
    puts("");
    for (int i = 0; i < count; ++i) {
        double point[3] = {0}, rangePoint[3] = {0};
        for (int j = 0; j < 3; ++j) {
            if (produced > 0 && i >= begin) point[j] = batch[j][i - begin];
            if (rangeProduced > 0 && i >= rangeBegin) rangePoint[j] = ranged[j][i - rangeBegin];
        }
        printf("%a", input[i]);
        print_point(point);
        print_point(rangePoint);
        if (stream && i >= warmup) {
            double peek[3], forming[3], update[3], value[3];
            CHECK(TA_MACD_Peek(stream, input[i], POINT(peek)));
            CHECK(TA_MACD_Peek(stream, input[i - 1], POINT(forming)));
            CHECK(TA_MACD_Update(stream, input[i], POINT(update)));
            CHECK(TA_MACD_Value(stream, POINT(value)));
            REQUIRE(memcmp(value, update, sizeof(value)) == 0);
            CHECK(TA_MACD_OutRange(stream, &offset, &size));
            REQUIRE(offset == begin && size == i - begin + 1);
            print_point(peek);
            print_point(forming);
            print_point(update);
        }
        puts("");
    }
    if (filled) CHECK(TA_MACD_Close(filled));
    if (stream) CHECK(TA_MACD_Close(stream));
    CHECK(TA_Shutdown());
    free(fill);
    free(ranged);
    free(batch);
    return EXIT_SUCCESS;
}
