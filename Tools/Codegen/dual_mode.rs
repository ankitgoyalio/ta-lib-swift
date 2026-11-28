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
    let tape_backed = matches!(name.as_str(), "HMA" | "TRIMA");
    let (protocol_name, history_parameter, history_argument, tape_parameter, tape_argument) = if tape_backed {
        ("TapeBackedAverage", ", sharesPrices: Bool = false", ", sharesPrices: sharesPrices",
         ", tape: RollingWindow<Double>?", ", tape: tape")
    } else { ("Sendable", "", "", "", "") };
    Ok(format!(r#"
{arms}
struct {name}Kernel: {protocol_name} {{
    private let lookback: Int
    private var modeA: {name}ModeA?
    private var modeB: {name}ModeB?

    init(context: CalculationContext{options}{history_parameter}) {{
        lookback = context.resolved{name}Lookback({positional_args})
        if {predicate} {{
            modeA = {name}ModeA(context: context{option_args}{history_argument})
        }} else {{
            modeB = {name}ModeB(context: context{option_args}{history_argument})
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

    func peek({scalars}, index: Int{tape_parameter}) -> Double {{
        if let modeA {{ return modeA.peek({args}, index: index{tape_argument}) }}
        return modeB!.peek({args}, index: index{tape_argument})
    }}

    mutating func update({scalars}, index: Int{tape_parameter}) -> Double? {{
        let value: Double?
        if modeA != nil {{
            value = modeA!.update({args}, index: index{tape_argument})
        }} else {{
            value = modeB!.update({args}, index: index{tape_argument})
        }}
        return index >= lookback ? value : nil
    }}
}}
"#))
}
