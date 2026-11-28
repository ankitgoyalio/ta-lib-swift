use ta_codegen_lib::backends::abstract_rows::FuncRow;
use ta_codegen_lib::ir::{FuncDef, Lang, Tier};
use ta_codegen_lib::streaming::StreamModel;

use crate::swift_api::{joined, Signature};

/// These six pinned bodies share one input tape and a comparison-only cache
/// per output direction. C selects a block scan for real Batch extrema and a
/// newest-tie cache for integer Batch extrema. The resolved stream plan
/// keeps the original index recurrence for each output type.
pub fn emit(function: &FuncDef, row: &FuncRow, model: &StreamModel<'_>) -> Option<String> {
    let (minimum, maximum, indices) = match function.name.as_str() {
        "MIN" => (true, false, false),
        "MAX" => (false, true, false),
        "MINMAX" => (true, true, false),
        "MININDEX" => (true, false, true),
        "MAXINDEX" => (false, true, true),
        "MINMAXINDEX" => (true, true, true),
        _ => return None,
    };
    let extrema = model.extrema().expect("expected pinned T4 extrema plan");
    assert_eq!(extrema.arrays, ["inReal"]);
    assert_eq!(function.resolve_alt(Tier::Batch, Lang::C).is_some(), indices);
    assert_eq!(function.resolve_alt(Tier::Stream, Lang::C).is_some(), !indices);

    let sig = Signature::new(row).expect("extrema signature");
    let name = &function.name;
    let value = sig.value_type(name, false);
    let batch = sig.value_type(name, true);
    let tie = if indices { "true" } else { "false" };
    let directions = format!("minimum: {minimum}, maximum: {maximum}, newestOnRescan: {tie}");
    let field = if indices { "index" } else { "value" };
    let select = if minimum && maximum {
        format!("{value}({})", joined(sig.outputs.iter().map(|output| {
            let direction = if output.label.starts_with("min") { "min" } else { "max" };
            format!("{}: result.{direction}!.{field}", output.label)
        })))
    } else {
        let direction = if minimum { "min" } else { "max" };
        format!("result.{direction}!.{field}")
    };
    let batch_body = if indices {
        let values = if sig.outputs.len() == 1 { "values".into() } else {
            format!("{batch}({})", joined(sig.outputs.iter().map(|output|
                format!("{}: values.map(\\.{})", output.label, output.label))))
        };
        format!("        let first = range.lowerBound - optInTimePeriod + 1\n        var state = RollingExtrema(period: optInTimePeriod, firstIndex: first, {directions})\n        var values: [{value}] = []\n        values.reserveCapacity(range.count)\n        for index in first...range.upperBound {{\n            if let result = state.update(inReal[index], index: index) {{ values.append(output(result)) }}\n        }}\n        return {values}")
    } else {
        let calc = |direction| format!("RollingExtrema.Direction.{direction}.batch(inReal, period: optInTimePeriod, range: range)");
        if minimum && maximum {
            format!("        return {batch}(\n            min: {},\n            max: {}\n        )", calc("minimum"), calc("maximum"))
        } else {
            format!("        return {}", calc(if minimum { "minimum" } else { "maximum" }))
        }
    };
    Some(format!(r#"
struct {name}Kernel: Sendable {{
    private var state: RollingExtrema

    init(context: CalculationContext, optInTimePeriod: Int) {{
        state = RollingExtrema(period: optInTimePeriod, {directions})
    }}

    static func batch(context: CalculationContext, inReal: [Double], optInTimePeriod: Int, range: ClosedRange<Int>) -> {batch} {{
{batch_body}
    }}

    func peek(inReal: Double, index: Int) -> {value} {{
        Self.output(state.peek(inReal, index: index))
    }}

    mutating func update(inReal: Double, index: Int) -> {value}? {{
        state.update(inReal, index: index).map(Self.output)
    }}

    private static func output(_ result: RollingExtrema.Result) -> {value} {{
        {select}
    }}
}}
"#))
}
