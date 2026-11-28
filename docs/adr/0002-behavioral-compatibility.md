# Match TA-Lib behavior through a Swift API

Use TA-Lib v0.8.3, commit `62021c1d14ef5499505af5547384cab509adf3fc`, as the authoritative function catalog and behavior reference. Expose typed batch calls, lookback, streaming, function metadata and invocation by name, configurable settings, and display shift through a Swift API. Require the full catalog and a passing upstream test suite against the Swift port before the first public release.

## Numerical parity

Compare output ranges, integer results, and validation behavior exactly. Compare ordinary floating-point calculations bit for bit on the same machine, with documented tolerances for transcendental functions and cross-machine comparisons.

## Upstream test coverage

Run the full pinned upstream regression suite and add Swift to its cross-language checks. Run the shared behavior assertions from tests that call C directly against the Swift API as well, adapting the calls to preserve the assertions. Require all of these checks to pass for the first public release.

Run the full upstream regression harness against Swift on Apple silicon macOS. Run the Swift behavior suite on an iOS simulator and verify a build for iOS devices.

## Performance

Streams advance from their existing state as observations arrive. Before release, benchmark batch throughput and streaming update cost against the pinned upstream C library on Apple silicon, including Swift input validation. Use the measurements to decide whether to set quantitative release thresholds.
