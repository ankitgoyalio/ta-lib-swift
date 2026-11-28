/* Replay the pinned regression suite's own pattern geometry and settings. */
#include <inttypes.h>

#include "ta_libc.h"
/* This standalone executable has no metadata ride-along. Keep the typed C calls. */
#define TA_META_FRAME_H
#include "test_candlestick.c"
#undef TA_CallFunc
#include "reference_replay.h"

static char **confirmation_selection;
static int confirmation_comparisons;

int server_verify_active(void) { return confirmation_selection != NULL; }
int server_verify_comparisons(void) { return confirmation_comparisons; }

static const ReplayRegistration *find_stream(const char *name)
{
    for (size_t i = 0; i < sizeof(stream_registration) / sizeof(*stream_registration); ++i) {
        if (strcmp(name, stream_registration[i].name) == 0)
            return &stream_registration[i];
    }
    return NULL;
}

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

static int write_metadata(const TA_FuncHandle *function)
{
    const TA_FuncInfo *info;
    const TA_InputParameterInfo *price;
    const TA_OutputParameterInfo *output;
    if (TA_GetFuncInfo(function, &info) != TA_SUCCESS || info->nbInput != 1 || info->nbOutput != 1 ||
        TA_GetInputParameterInfo(function, 0, &price) != TA_SUCCESS || price->type != TA_Input_Price ||
        price->flags != (TA_IN_PRICE_OPEN | TA_IN_PRICE_HIGH | TA_IN_PRICE_LOW | TA_IN_PRICE_CLOSE) ||
        TA_GetOutputParameterInfo(function, 0, &output) != TA_SUCCESS || output->type != TA_Output_Integer)
        return 0;

    printf("CANDLE_METADATA {\"identifier\":\"%s\",\"group\":\"%s\",\"name\":\"%s\",\"streaming\":%s,"
           "\"inputs\":[[\"inOpen\",\"real\"],[\"inHigh\",\"real\"],[\"inLow\",\"real\"],[\"inClose\",\"real\"]],"
           "\"outputs\":[[\"%s\",\"integer\"]],\"parameters\":[",
           info->name, info->group, info->hint, (info->flags & TA_FUNC_FLG_STREAM) ? "true" : "false", output->paramName);
    for (unsigned int i = 0; i < info->nbOptInput; ++i) {
        const TA_OptInputParameterInfo *option;
        if (TA_GetOptInputParameterInfo(function, i, &option) != TA_SUCCESS || option->type != TA_OptInput_RealRange)
            return 0;
        const TA_RealRange *range = option->dataSet;
        printf("%s[\"%s\",\"%s\",%.17g,%.17g,%.17g]", i == 0 ? "" : ",", option->paramName,
               option->displayName, option->defaultValue, range->min, range->max);
    }
    puts("]}");
    return 1;
}

static int write_stream(const char *name, const TA_FuncHandle *function, int extra)
{
    const ReplayRegistration *entry = find_stream(name);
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
    if (entry->replay(pbCur, data, extra, 0, options) != EXIT_SUCCESS)
        return 0;
    puts("CANDLE_STREAM_END");
    return 1;
}

static int write_scenarios(const char *name, int confirmation)
{
    const TA_FuncHandle *function;
    TA_ParamHolder *params;
    int output[PB_N];
    if (TA_GetFuncHandle(name, &function) != TA_SUCCESS ||
        TA_ParamHolderAlloc(function, &params) != TA_SUCCESS)
        return 0;
    int success = 0;
    if (!confirmation && !write_metadata(function))
        goto done;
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
        int lookback, shift;
        if (apply_cdl_globals(&cdlGlobalsMatrix[row]) != TA_TEST_PASS ||
            TA_GetLookback(params, &lookback) != TA_SUCCESS ||
            TA_GetDisplayShift(params, 0, &shift) != TA_SUCCESS)
            goto done;
        for (int leg = 0; leg < 2; ++leg) {
            int offset, count;
            /* On the confirmation tape, begin the restricted range at the
             * first confirmation so the detection must come from warm-up. */
            const int ranged_start = confirmation ? pbEi[1] : lookback + 11;
            const int start = leg == 0 ? 0 : ranged_start;
            if (TA_CallFunc(params, start, pbCur - 1, &offset, &count) != TA_SUCCESS)
                goto done;
            if (confirmation && leg == 1 && (offset != start || count == 0 || output[0] != 200))
                goto done;
            printf("CANDLE_CASE {\"start\":%d,\"end\":%d,\"lookback\":%d,\"shift\":%d,\"offset\":%d,\"values\":[",
                   start, pbCur - 1, lookback, shift, offset);
            for (int i = 0; i < count; ++i)
                printf("%s%d", i == 0 ? "" : ",", output[i]);
            printf("],\"settings\":");
            write_settings();
            printf("}\n");
        }
        /* Open through the first detection and check the pending confirmation
         * on the first Update and Peek. The regular tape uses minimum history. */
        const int extra = confirmation ? pbEi[0] - lookback : 0;
        if (extra < 0 || !write_stream(name, function, extra))
            goto done;
    }
    success = 1;

done:
    TA_ParamHolderFree(params);
    return success;
}

/* Reuse the upstream confirmation assertions and their cross-language hook.
 * The predicate builders above exercise detection independently. */
ErrorNumber server_verify(const char *name, TA_Integer start, TA_Integer end, int count,
                          TA_RetCode rc, TA_Integer offset, TA_Integer produced,
                          const TA_Real *inputs[], const double options[], int option_count,
                          const TA_Real *reals[], const TA_Integer *integers[])
{
    (void)start; (void)end; (void)count; (void)rc; (void)offset; (void)produced;
    (void)inputs; (void)options; (void)option_count; (void)reals; (void)integers;
    for (char **selected = confirmation_selection; *selected; ++selected) {
        if (strcmp(name, *selected) == 0 &&
            (!write_scenarios(name, 1) || TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS))
            return TA_TSTCDL_PREDICATE_MISMATCH;
    }
    ++confirmation_comparisons;
    return TA_TEST_PASS;
}

#define CANDLE_SCENARIO(name, builder, conditions) do { \
    if (TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS) return EXIT_FAILURE; \
    pb_reset(); \
    builder(); \
    if (pb_check_mcdc(#name, TA_ ## name, conditions) != TA_TEST_PASS || \
        !write_scenarios(#name, 0)) return EXIT_FAILURE; \
} while (0)

#define CANDLE_PENETRATION_SCENARIO(name, builder, penetration, conditions) do { \
    if (TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS) return EXIT_FAILURE; \
    pb_reset(); \
    builder(); \
    if (pb_check_mcdc_p(#name, TA_ ## name, penetration, conditions) != TA_TEST_PASS || \
        !write_scenarios(#name, 0)) return EXIT_FAILURE; \
} while (0)

int main(int argc, char **argv)
{
    if (TA_Initialize() != TA_SUCCESS)
        return EXIT_FAILURE;
#include "candle_scenarios.inc"
    if (argc > 1) {
        confirmation_selection = argv + 1;
        if (TA_RestoreCandleDefaultSettings(TA_AllCandleSettings) != TA_SUCCESS ||
            test_hikkake_predicate_coverage() != TA_TEST_PASS)
            return EXIT_FAILURE;
    }
    return TA_Shutdown() == TA_SUCCESS ? EXIT_SUCCESS : EXIT_FAILURE;
}
