/* Public C observations for EMA's Swift regression replay. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ta_libc.h"

#define REQUIRE(condition) do { if (!(condition)) { \
    fprintf(stderr, "C EMA reference failed: %s\n", #condition); return EXIT_FAILURE; \
} } while (0)
#define CHECK(call) REQUIRE((call) == TA_SUCCESS)

int compare_ema(const double *input, int count, int period, unsigned int stabilization, int extra)
{
    double *batch = calloc((size_t)count, sizeof(*batch));
    double *ranged = calloc((size_t)count, sizeof(*ranged));
    double *fill = calloc((size_t)count, sizeof(*fill));
    REQUIRE(batch && ranged && fill);
    CHECK(TA_Initialize());
    CHECK(TA_SetUnstablePeriod(TA_FUNC_UNST_EMA, stabilization));

    int lookback = TA_EMA_Lookback(period);
    REQUIRE(lookback >= 0);
    int begin, produced, rangeBegin, rangeProduced;
    int start = lookback + 7;
    if (start >= count) start = count - 1;
    CHECK(TA_EMA(0, count - 1, input, period, &begin, &produced, batch));
    CHECK(TA_EMA(start, count - 1, input, period, &rangeBegin, &rangeProduced, ranged));

    // Exercise insufficient history even when the corpus easily satisfies Lookback.
    if (lookback > 0) {
        int shortCount = lookback < count ? lookback : count;
        TA_EMA_Stream *shortStream = NULL;
        double ignored;
        int offset, size;
        REQUIRE(TA_EMA_Open(&shortStream, input, shortCount, period, &ignored)
                == TA_INSUFFICIENT_HISTORY && shortStream == NULL);
        REQUIRE(TA_EMA_OpenAndFill(&shortStream, input, shortCount, period, &offset, &size, fill)
                == TA_INSUFFICIENT_HISTORY && shortStream == NULL);
    }

    int warmup = lookback + 1 + extra;
    if (warmup > count) warmup = count;
    TA_EMA_Stream *stream = NULL, *filled = NULL;
    double initial = 0;
    if (produced > 0) {
        int fillBegin, fillCount, streamBegin, streamCount;
        double value;
        CHECK(TA_EMA_Open(&stream, input, warmup, period, &initial));
        CHECK(TA_EMA_Value(stream, &value));
        REQUIRE(memcmp(&initial, &value, sizeof(value)) == 0);
        CHECK(TA_EMA_OutRange(stream, &streamBegin, &streamCount));
        REQUIRE(streamBegin == begin && streamCount == warmup - begin);
        CHECK(TA_EMA_OpenAndFill(&filled, input, count, period, &fillBegin, &fillCount, fill));
        REQUIRE(fillBegin == begin && fillCount == produced);
        REQUIRE(memcmp(batch, fill, (size_t)produced * sizeof(*fill)) == 0);
        CHECK(TA_EMA_OutRange(filled, &fillBegin, &fillCount));
        REQUIRE(fillBegin == begin && fillCount == produced);
        CHECK(TA_EMA_Value(filled, &value));
        REQUIRE(memcmp(&value, &fill[produced - 1], sizeof(value)) == 0);
    }
    printf("%d %d %d %d %d %d %d %a\n",
           lookback, begin, produced, start, rangeBegin, rangeProduced, warmup, initial);
    for (int i = 0; i < count; ++i) {
        printf("%a %a %a", input[i],
               produced > 0 && i >= begin ? batch[i - begin] : 0.0,
               rangeProduced > 0 && i >= rangeBegin ? ranged[i - rangeBegin] : 0.0);
        if (stream && i >= warmup) {
            double peek, forming, update, value;
            int offset, size;
            CHECK(TA_EMA_Peek(stream, input[i], &peek));
            CHECK(TA_EMA_Peek(stream, input[i - 1], &forming));
            CHECK(TA_EMA_Update(stream, input[i], &update));
            CHECK(TA_EMA_Value(stream, &value));
            REQUIRE(memcmp(&value, &update, sizeof(value)) == 0);
            CHECK(TA_EMA_OutRange(stream, &offset, &size));
            REQUIRE(offset == begin && size == i - begin + 1);
            printf(" %a %a %a", peek, forming, update);
        }
        puts("");
    }
    if (filled) CHECK(TA_EMA_Close(filled));
    if (stream) CHECK(TA_EMA_Close(stream));
    CHECK(TA_Shutdown());
    free(fill);
    free(ranged);
    free(batch);
    return EXIT_SUCCESS;
}
