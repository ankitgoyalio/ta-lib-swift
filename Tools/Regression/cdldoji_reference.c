/* Development-only comparison against the pinned CDLDOJI C API. */
#include <stdio.h>
#include <stdlib.h>

#include "ta_libc.h"

#define CHECK(call) do { \
    if ((call) != TA_SUCCESS) { \
        fprintf(stderr, "CDLDOJI reference failed: %s\n", #call); \
        goto cleanup; \
    } \
} while (0)

int compare_cdldoji(int count, double data[6][count], int warmup,
                    TA_RangeType range_type, int period, double factor)
{
    if (period < 0 || warmup <= period || warmup >= count)
        return EXIT_FAILURE;

    int status = EXIT_FAILURE;
    TA_CDLDOJI_Stream *stream = NULL, *filled = NULL;
    int *fill = calloc((size_t)count, sizeof(*fill));
    int *batch = calloc((size_t)count, sizeof(*batch));
    int *tail = calloc((size_t)count, sizeof(*tail));
    if (!fill || !batch || !tail)
        goto cleanup;

    double *open = data[0], *high = data[1], *low = data[2], *close = data[3];
    int lookback, initial, offset, produced, batch_offset, batch_count, tail_offset, tail_count;
    CHECK(TA_Initialize());
    CHECK(TA_SetCandleSettings(TA_BodyDoji, range_type, period, factor));
    lookback = TA_CDLDOJI_Lookback();
    CHECK(TA_CDLDOJI_Open(&stream, open, high, low, close, warmup, &initial));
    CHECK(TA_CDLDOJI_OpenAndFill(&filled, open, high, low, close, count, &offset, &produced, fill));
    CHECK(TA_CDLDOJI(0, count - 1, open, high, low, close, &batch_offset, &batch_count, batch));
    CHECK(TA_CDLDOJI(warmup, count - 1, open, high, low, close, &tail_offset, &tail_count, tail));
    printf("%d %d %d %d %d %d %d %d\n", lookback, initial, offset, produced,
           batch_offset, batch_count, tail_offset, tail_count);
    for (int i = 0; i < count; ++i) {
        printf("%a %a %a %a %d %d", open[i], high[i], low[i], close[i],
               i < offset ? 0 : fill[i - offset], i < batch_offset ? 0 : batch[i - batch_offset]);
        if (i >= warmup) {
            int peek, forming, update;
            CHECK(TA_CDLDOJI_Peek(stream, open[i], high[i], low[i], close[i], &peek));
            CHECK(TA_CDLDOJI_Peek(stream, open[i - 1], high[i - 1], low[i - 1], close[i - 1], &forming));
            CHECK(TA_CDLDOJI_Update(stream, open[i], high[i], low[i], close[i], &update));
            printf(" %d %d %d %d", peek, forming, update, tail[i - tail_offset]);
        }
        putchar('\n');
    }
    status = EXIT_SUCCESS;

cleanup:
    if (stream) TA_CDLDOJI_Close(stream);
    if (filled) TA_CDLDOJI_Close(filled);
    TA_Shutdown();
    free(fill);
    free(batch);
    free(tail);
    return status;
}
