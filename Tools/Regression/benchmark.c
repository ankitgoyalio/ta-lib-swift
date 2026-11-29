#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "ta_libc.h"

enum { bars = 262144, history = 256, trials = 9 };
static double close_price[bars], open_price[bars], high[bars], low[bars];
static double line[bars], signal_values[bars], histogram[bars];
static int pattern[bars];
static struct { double line, signal, histogram; } macd_updates[bars - history];

typedef struct {
    uint64_t nanos;
    int offset, count;
    uint64_t hash;
} Sample;

static void check(TA_RetCode code)
{
    if (code != TA_SUCCESS) {
        fprintf(stderr, "TA-Lib returned %d\n", code);
        exit(EXIT_FAILURE);
    }
}

static uint64_t tick(void)
{
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static uint64_t mix(uint64_t hash, uint64_t word)
{
    return (hash ^ word) * UINT64_C(1099511628211);
}

static uint64_t double_word(double value)
{
    uint64_t word;
    memcpy(&word, &value, sizeof(word));
    return word;
}

static uint64_t hash_reals(uint64_t hash, const double *values, int count)
{
    for (int i = 0; i < count; ++i)
        hash = mix(hash, double_word(values[i]));
    return hash;
}

static uint64_t hash_integers(int count)
{
    uint64_t hash = 0;
    for (int i = 0; i < count; ++i)
        hash = mix(hash, (uint64_t)(int64_t)pattern[i]);
    return hash;
}

static Sample sma_batch(void)
{
    Sample sample;
    uint64_t start = tick();
    check(TA_SMA(0, bars - 1, close_price, 30, &sample.offset, &sample.count, line));
    sample.nanos = tick() - start;
    sample.hash = hash_reals(0, line, sample.count);
    return sample;
}

static Sample sma_update(void)
{
    TA_SMA_Stream *stream;
    double value;
    check(TA_SMA_Open(&stream, close_price, history, 30, &value));
    uint64_t start = tick();
    for (int i = history; i < bars; ++i)
        check(TA_SMA_Update(stream, close_price[i], &line[i - history]));
    Sample sample = { tick() - start, history, bars - history, 0 };
    check(TA_SMA_Close(stream));
    sample.hash = hash_reals(0, line, sample.count);
    return sample;
}

static Sample macd_batch(void)
{
    Sample sample;
    uint64_t start = tick();
    check(TA_MACD(0, bars - 1, close_price, 12, 26, 9,
                  &sample.offset, &sample.count, line, signal_values, histogram));
    sample.nanos = tick() - start;
    sample.hash = hash_reals(0, line, sample.count);
    sample.hash = hash_reals(sample.hash, signal_values, sample.count);
    sample.hash = hash_reals(sample.hash, histogram, sample.count);
    return sample;
}

static Sample macd_update(void)
{
    TA_MACD_Stream *stream;
    double initial[3];
    check(TA_MACD_Open(&stream, close_price, history, 12, 26, 9, &initial[0], &initial[1], &initial[2]));
    uint64_t start = tick();
    for (int i = history; i < bars; ++i) {
        int j = i - history;
        check(TA_MACD_Update(stream, close_price[i], &macd_updates[j].line,
                            &macd_updates[j].signal, &macd_updates[j].histogram));
    }
    Sample sample = { tick() - start, history, bars - history, 0 };
    check(TA_MACD_Close(stream));
    for (int i = 0; i < sample.count; ++i) sample.hash = mix(sample.hash, double_word(macd_updates[i].line));
    for (int i = 0; i < sample.count; ++i) sample.hash = mix(sample.hash, double_word(macd_updates[i].signal));
    for (int i = 0; i < sample.count; ++i) sample.hash = mix(sample.hash, double_word(macd_updates[i].histogram));
    return sample;
}

static Sample doji_batch(void)
{
    Sample sample;
    uint64_t start = tick();
    check(TA_CDLDOJI(0, bars - 1, open_price, high, low, close_price, &sample.offset, &sample.count, pattern));
    sample.nanos = tick() - start;
    sample.hash = hash_integers(sample.count);
    return sample;
}

static Sample doji_update(void)
{
    TA_CDLDOJI_Stream *stream;
    int value;
    check(TA_CDLDOJI_Open(&stream, open_price, high, low, close_price, history, &value));
    uint64_t start = tick();
    for (int i = history; i < bars; ++i)
        check(TA_CDLDOJI_Update(stream, open_price[i], high[i], low[i], close_price[i], &pattern[i - history]));
    Sample sample = { tick() - start, history, bars - history, 0 };
    check(TA_CDLDOJI_Close(stream));
    sample.hash = hash_integers(sample.count);
    return sample;
}

static int compare_time(const void *a, const void *b)
{
    double lhs = *(const double *)a, rhs = *(const double *)b;
    return (lhs > rhs) - (lhs < rhs);
}

static void report(const char *name, const char *operation, int observations, Sample (*run)(void))
{
    Sample expected = run();
    (void)run();
    double times[trials];
    for (int i = 0; i < trials; ++i) {
        Sample sample = run();
        if (sample.offset != expected.offset || sample.count != expected.count || sample.hash != expected.hash) {
            fprintf(stderr, "%s %s result changed between trials\n", name, operation);
            exit(EXIT_FAILURE);
        }
        times[i] = (double)sample.nanos / observations;
    }
    qsort(times, trials, sizeof(times[0]), compare_time);
    printf("c\t%s\t%s\t%d\t%d\t%" PRIx64 "\t%.6f\t%.6f\t%.6f\n", name, operation,
           expected.offset, expected.count, expected.hash, times[trials / 2], times[0], times[trials - 1]);
}

int main(void)
{
    for (int i = 0; i < bars; ++i) {
        close_price[i] = 80 + ((i * 73 + (i / 97) * 13) % 4096) / 128.0;
        open_price[i] = close_price[i] + ((i * 19) % 17 - 8) / 16.0;
        high[i] = (open_price[i] > close_price[i] ? open_price[i] : close_price[i]) + 0.5;
        low[i] = (open_price[i] < close_price[i] ? open_price[i] : close_price[i]) - 0.25;
    }
    check(TA_Initialize());
    report("SMA", "batch", bars, sma_batch);
    report("SMA", "update", bars - history, sma_update);
    report("MACD", "batch", bars, macd_batch);
    report("MACD", "update", bars - history, macd_update);
    report("CDLDOJI", "batch", bars, doji_batch);
    report("CDLDOJI", "update", bars - history, doji_update);
    check(TA_Shutdown());
    return EXIT_SUCCESS;
}
