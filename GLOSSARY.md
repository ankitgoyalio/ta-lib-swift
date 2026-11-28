# Technical analysis

This context covers calculations over ordered numerical series used in market analysis, including technical indicators and candlestick patterns.

## Language

**TA Function**:
A named calculation in the TA-Lib catalog that takes one or more aligned input series and produces one or more output series.

**Candlestick Pattern**:
A **TA Function** that uses open, high, low, and close prices to report whether a price formation occurs at a given observation.

**Batch Calculation**:
A **TA Function** evaluated over a requested range of an input series.

**Streaming Calculation**:
A **TA Function** that advances one observation at a time as new data arrives.

**Lookback**:
The number of preceding observations a **TA Function** requires before it can produce a result for an observation. It can vary with the function's parameters and settings.

**Warm-up History**:
The initial sequence of observations used to establish a **Streaming Calculation** and produce its first result.

**Output Offset**:
The index in the original input series that corresponds to the first value produced by a **Batch Calculation** with at least one result.

**Display Shift**:
The number of observations ahead of or behind a result's own observation at which a chart should plot that result.

**Function Metadata**:
The description of a **TA Function**, including its group, inputs, outputs, configurable parameters, and supported capabilities.
