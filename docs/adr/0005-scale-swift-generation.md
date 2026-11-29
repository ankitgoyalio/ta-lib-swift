# Generate the catalog from pinned TA-Lib definitions and stream plans

Extend the checked-in Swift generator into a catalog-driven backend that reuses the pinned TA-Lib parser, metadata, and stream analysis, with shared Swift API and regression adapters. The four prototypes demonstrate parity for representative calculations and show where state, settings, and initialization need distinct lowering. Keep those differences in stream-plan emitters and narrowly scoped, reference-tested kernel overrides. Ship checked-in native Swift through SwiftPM and retain the full-catalog and parity requirements of [ADR 0002](0002-behavioral-compatibility.md).

The [generation plan](../design/catalog-generation.md) records the evidence, integration seams, and ownership for [issue #7](https://github.com/ankitgoyalio/ta-lib-swift/issues/7).
