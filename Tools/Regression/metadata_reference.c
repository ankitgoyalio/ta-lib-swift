/* Read the public abstract catalog independently of the generator. */
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "ta_libc.h"

#define CHECK(call) do { if ((call) != TA_SUCCESS) return EXIT_FAILURE; } while (0)

static void print_real(double value)
{
    uint64_t bits;
    memcpy(&bits, &value, sizeof(bits));
    printf("\t%016" PRIx64, bits);
}

static void print_identifier(const TA_FuncInfo *info, void *unused)
{
    (void)unused;
    puts(info->name);
}

int print_catalog(void)
{
    CHECK(TA_Initialize());
    CHECK(TA_ForEachFunc(print_identifier, NULL));
    CHECK(TA_Shutdown());
    return EXIT_SUCCESS;
}

int print_metadata(const char *name)
{
    const TA_FuncHandle *handle;
    const TA_FuncInfo *info;
    TA_ParamHolder *parameters;
    int lookback;
    CHECK(TA_Initialize());
    CHECK(TA_GetFuncHandle(name, &handle));
    CHECK(TA_GetFuncInfo(handle, &info));
    printf("%s\t%s\t%s\t%d\n", info->name, info->group, info->hint,
           (info->flags & TA_FUNC_FLG_STREAM) != 0);
    CHECK(TA_ParamHolderAlloc(handle, &parameters));
    CHECK(TA_GetLookback(parameters, &lookback));
    printf("lookback\t%d\n", lookback);

    static const struct { unsigned flag; const char *name; } components[] = {
        { TA_IN_PRICE_OPEN, "inOpen" }, { TA_IN_PRICE_HIGH, "inHigh" },
        { TA_IN_PRICE_LOW, "inLow" }, { TA_IN_PRICE_CLOSE, "inClose" },
        { TA_IN_PRICE_VOLUME, "inVolume" }, { TA_IN_PRICE_OPENINTEREST, "inOpenInterest" },
    };
    for (unsigned i = 0; i < info->nbInput; ++i) {
        const TA_InputParameterInfo *input;
        CHECK(TA_GetInputParameterInfo(handle, i, &input));
        if (input->type == TA_Input_Price) {
            for (size_t j = 0; j < sizeof(components) / sizeof(*components); ++j) {
                if (input->flags & components[j].flag)
                    printf("input\treal\t%s\n", components[j].name);
            }
        } else {
            printf("input\t%s\t%s\n",
                   input->type == TA_Input_Integer ? "integer" : "real", input->paramName);
        }
    }

    for (unsigned i = 0; i < info->nbOptInput; ++i) {
        const TA_OptInputParameterInfo *option;
        CHECK(TA_GetOptInputParameterInfo(handle, i, &option));
        switch (option->type) {
        case TA_OptInput_IntegerRange: {
            const TA_IntegerRange *range = option->dataSet;
            printf("option\tinteger\t%s\t%s\t%d\t%d\t%d\n", option->paramName, option->displayName,
                   (int)option->defaultValue, range->min, range->max);
            break;
        }
        case TA_OptInput_IntegerList: {
            const TA_IntegerList *list = option->dataSet;
            printf("option\tintegerList\t%s\t%s\t%d", option->paramName, option->displayName,
                   (int)option->defaultValue);
            for (unsigned j = 0; j < list->nbElement; ++j)
                printf("\t%d\t%s", list->data[j].value, list->data[j].string);
            putchar('\n');
            break;
        }
        case TA_OptInput_RealRange: {
            const TA_RealRange *range = option->dataSet;
            printf("option\treal\t%s\t%s", option->paramName, option->displayName);
            print_real(option->defaultValue);
            print_real(range->min);
            print_real(range->max);
            putchar('\n');
            break;
        }
        default:
            fprintf(stderr, "%s: unsupported abstract option type for %s\n", name, option->paramName);
            return EXIT_FAILURE;
        }
    }

    for (unsigned i = 0; i < info->nbOutput; ++i) {
        const TA_OutputParameterInfo *output;
        CHECK(TA_GetOutputParameterInfo(handle, i, &output));
        int shift;
        CHECK(TA_GetDisplayShift(parameters, i, &shift));
        printf("output\t%s\t%s\t%d\t%d\n",
               output->type == TA_Output_Integer ? "integer" : "real", output->paramName,
               (output->flags & TA_OUT_DISPLAY_SHIFT) != 0, shift);
    }
    CHECK(TA_ParamHolderFree(parameters));
    CHECK(TA_Shutdown());
    return EXIT_SUCCESS;
}
