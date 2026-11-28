/* Replay the pinned regression suite's own pattern geometry and settings. */
#include <inttypes.h>

#include "ta_libc.h"
/* This standalone executable has no metadata ride-along. Keep the typed C calls. */
#define TA_META_FRAME_H
#include "test_candlestick.c"
#undef TA_CallFunc
#include "reference_replay.h"

int server_verify_active(void) { return 0; }

static void write_prices(const double *series)
{
    putchar('"');
    for (int i = 0; i < pbCur; ++i) {
        uint64_t bits;
        memcpy(&bits, &series[i], sizeof(bits));
        printf("%016" PRIx64, bits);
    }
    putchar('"');
}


static void write_settings(void)
{
    printf("[");
    for (int i = 0; i < TA_NB_CANDLE_SETTING; ++i) {
        const TA_CandleSetting *setting = &TA_Globals->candleSettings[i];
        printf("%s[%d,%d,%.17g]", i == 0 ? "" : ",", (int)setting->rangeType,
               setting->avgPeriod, setting->factor);
    }
    printf("]");
}

static int write_stream(const char *name, const TA_FuncHandle *function)
{
    const ReplayRegistration *entry = NULL;
    for (size_t i = 0; i < sizeof(stream_registration) / sizeof(*stream_registration); ++i) {
        if (strcmp(name, stream_registration[i].name) == 0) {
            entry = &stream_registration[i];
            break;
        }
    }
    /* CDLDOJI uses its existing prototype-specific replay adapter. */
    if (entry == NULL)
        return strcmp(name, "CDLDOJI") == 0;

    char option[32];
    char *options[] = { option };
    if (entry->option_count > 0) {
        const TA_OptInputParameterInfo *info;
        if (entry->option_count != 1 ||
            TA_GetOptInputParameterInfo(function, 0, &info) != TA_SUCCESS ||
            info->type != TA_OptInput_RealRange)
            return 0;
        snprintf(option, sizeof(option), "%.17g", info->defaultValue);
    }

    double data[6][pbCur];
    memcpy(data[0], pbO, sizeof(data[0]));
    memcpy(data[1], pbH, sizeof(data[1]));
    memcpy(data[2], pbL, sizeof(data[2]));
    memcpy(data[3], pbC, sizeof(data[3]));

    printf("CANDLE_STREAM {\"count\":%d,\"settings\":", pbCur);
    write_settings();
    printf("}\n");
    if (entry->replay(pbCur, data, 0, 0, options) != EXIT_SUCCESS)
        return 0;
    puts("CANDLE_STREAM_END");
    return 1;
}

static int write_scenarios(const char *name)
{
    const TA_FuncHandle *function;
    TA_ParamHolder *params;
    int output[PB_N];
    if (TA_GetFuncHandle(name, &function) != TA_SUCCESS ||
        TA_ParamHolderAlloc(function, &params) != TA_SUCCESS)
        return 0;
    int success = 0;
    if (TA_SetInputParamPricePtr(params, 0, pbO, pbH, pbL, pbC, NULL, NULL) != TA_SUCCESS ||
        TA_SetOutputParamIntegerPtr(params, 0, output) != TA_SUCCESS)
        goto done;

    printf("CANDLE_INPUT {\"function\":\"%s\",\"inOpen\":", name);
    write_prices(pbO);
    printf(",\"inHigh\":");
    write_prices(pbH);
    printf(",\"inLow\":");
    write_prices(pbL);
    printf(",\"inClose\":");
    write_prices(pbC);
    printf("}\n");

    for (unsigned int row = 0; row < NB_CDL_GLOBALS; ++row) {
        int lookback;
        if (apply_cdl_globals(&cdlGlobalsMatrix[row]) != TA_TEST_PASS ||
            TA_GetLookback(params, &lookback) != TA_SUCCESS)
            goto done;
        for (int leg = 0; leg < 2; ++leg) {
            int offset, count;
            const int start = leg == 0 ? 0 : lookback + 11;
            if (TA_CallFunc(params, start, pbCur - 1, &offset, &count) != TA_SUCCESS)
                goto done;
            printf("CANDLE_CASE {\"start\":%d,\"end\":%d,\"lookback\":%d,\"offset\":%d,\"values\":[",
                   start, pbCur - 1, lookback, offset);
            for (int i = 0; i < count; ++i)
                printf("%s%d", i == 0 ? "" : ",", output[i]);
            printf("],\"settings\":");
            write_settings();
            printf("}\n");
        }
        if (!write_stream(name, function))
            goto done;
    }
    success = 1;

done:
    TA_ParamHolderFree(params);
    return success;
}

#define CANDLE_SCENARIO(name, builder, conditions) do { \
    if (TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS) return EXIT_FAILURE; \
    pb_reset(); \
    builder(); \
    if (pb_check_mcdc(#name, TA_ ## name, conditions) != TA_TEST_PASS || \
        !write_scenarios(#name)) return EXIT_FAILURE; \
} while (0)

#define CANDLE_PENETRATION_SCENARIO(name, builder, penetration, conditions) do { \
    if (TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS) return EXIT_FAILURE; \
    pb_reset(); \
    builder(); \
    if (pb_check_mcdc_p(#name, TA_ ## name, penetration, conditions) != TA_TEST_PASS || \
        !write_scenarios(#name)) return EXIT_FAILURE; \
} while (0)

int main(void)
{
    if (TA_Initialize() != TA_SUCCESS)
        return EXIT_FAILURE;
#include "candle_scenarios.inc"
    return TA_Shutdown() == TA_SUCCESS ? EXIT_SUCCESS : EXIT_FAILURE;
}
