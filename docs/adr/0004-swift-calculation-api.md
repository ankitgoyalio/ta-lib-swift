# Represent calculation results and settings with Swift values

Batch calls accept an optional zero-based input range and default to the full series. They return the computed values and their output offset in the original series. Multi-output functions return named series with a shared offset. Use `Double` for real-valued inputs and outputs and `Int` for integer outputs.

Each calculation context holds immutable settings so callers can use different configurations concurrently. A stream retains the settings it opened with and requires enough history to produce its first result. Updating commits a closed observation, while peeking evaluates a forming observation without advancing the stream.

## Input alignment and empty results

Typed batch calls take the input series each function declares, aligned by index. Each series must cover the requested range and its lookback. With the default full range, all input series must have equal length. A valid batch call with no computable values, including empty input with the default range, returns empty series and no output offset. Opening a stream with insufficient history throws an error.

## Errors and stream copies

Throw Swift errors with distinct cases for validation failures such as invalid parameters, invalid start or end indices, misaligned inputs, and insufficient history. Reject non-finite observations in batch inputs and stream-opening history, and identify the series and index when available. A rejected stream update leaves the stream unchanged so the caller can retry with corrected data. Streams have value semantics, so a copy can advance independently of its source.

## Dynamic calls

Use upstream function identifiers such as `MACD` for lookup and invocation by name. Expose named inputs, parameters, and outputs as typed Swift values. Dynamic calls share the validation and calculation behavior of typed calls.
