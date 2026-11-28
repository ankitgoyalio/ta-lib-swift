// Both arms use kernel transitions over the same input signature. The
// selected arm lives for the lifetime of a stream and is mutated in place.
use ta_codegen_lib::ir::{Lang, ParamType, Tier};
use ta_codegen_lib::streaming::DualModePlan;

use crate::pointwise::expression;
use crate::swift_api::joined;

pub fn emit(plan: &DualModePlan<'_>, arms: &str) -> Result<String, String> {
    let function = plan.func;
    if function.outputs.len() != 1 || function.outputs[0].param_type != ParamType::Real
        || function.inputs.iter().any(|input| input.param_type != ParamType::Real)
        || [Tier::Batch, Tier::Stream].iter().any(|tier| function.resolve_alt(*tier, Lang::C).is_some())
    {
        return Err("dual-mode arms require one real output and equivalent Batch and Stream paths".into());
    }
    let name = &function.name;
    let predicate = expression(&plan.predicate)?;
    let options = function.optional_inputs.iter().map(|option| {
        let ty = match option.param_type {
            ParamType::Integer => "Int",
            ParamType::Real => "Double",
            _ => return Err("unsupported dual-mode parameter"),
        };
        Ok(format!(", {}: {ty}", option.name))
    }).collect::<Result<String, _>>()?;
    let option_args = function.optional_inputs.iter().map(|opt| format!(", {}: {}", opt.name, opt.name)).collect::<String>();
    let positional_args = joined(function.optional_inputs.iter().map(|opt| opt.name.clone()));
    let scalars = joined(function.inputs.iter().map(|input| format!("{}: Double", input.name)));
    let arrays = joined(function.inputs.iter().map(|input| format!("{}: [Double]", input.name)));
    let at_index = joined(function.inputs.iter().map(|input| format!("{}: {}[index]", input.name, input.name)));
    let args = joined(function.inputs.iter().map(|input| format!("{}: {}", input.name, input.name)));
    Ok(format!(r#"
{arms}
struct {name}Kernel: Sendable {{
    private let lookback: Int
    private var modeA: {name}ModeA?
    private var modeB: {name}ModeB?

    init(context: CalculationContext{options}) {{
        lookback = context.resolved{name}Lookback({positional_args})
        if {predicate} {{
            modeA = {name}ModeA(context: context{option_args})
        }} else {{
            modeB = {name}ModeB(context: context{option_args})
        }}
    }}

    static func batch(
        context: CalculationContext, {arrays}{options}, range: ClosedRange<Int>
    ) -> [Double] {{
        var kernel = Self(context: context{option_args})
        let seed = range.lowerBound - kernel.lookback
        var result: [Double] = []
        result.reserveCapacity(range.count)
        for index in seed...range.upperBound {{
            if let value = kernel.update({at_index}, index: index - seed) {{
                result.append(value)
            }}
        }}
        return result
    }}

    func peek({scalars}, index: Int) -> Double {{
        if let modeA {{ return modeA.peek({args}, index: index) }}
        return modeB!.peek({args}, index: index)
    }}

    mutating func update({scalars}, index: Int) -> Double? {{
        let value: Double?
        if modeA != nil {{
            value = modeA!.update({args}, index: index)
        }} else {{
            value = modeB!.update({args}, index: index)
        }}
        return index >= lookback ? value : nil
    }}
}}
"#))
}
