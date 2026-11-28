// MA delegates a complete range to one callee, preserving that callee's seed
// and Batch/Stream choices. The MAMA arm forwards its primary output.
use std::collections::BTreeMap;
use std::fmt::Write;

use ta_codegen_lib::ir::{EnumDef, FuncDef};
use ta_codegen_lib::streaming::{DispatchPlan, OutSlot};

pub fn enum_source(definition: &EnumDef) -> String {
    let mut source = String::from("/// A moving-average selection with its pinned TA-Lib raw value.\npublic enum MovingAverageType: Int, CaseIterable, Sendable {\n");
    for member in &definition.variants {
        let name = crate::swift_api::identifier(&member.name.to_lowercase());
        if member.name == "DISABLED" {
            source.push_str("    /// Return the input directly, independent of the period.\n");
        } else if member.name == "DEFAULT" {
            source.push_str("    /// Use the default average for the calculation that receives this value.\n");
        }
        writeln!(source, "    case {name} = {}", member.value).unwrap();
    }
    source.push_str("}\n\nextension MovingAverageType {\n    func resolvingDefault(as fallback: Self) -> Self {\n        self == .default ? fallback : self\n    }\n}\n");
    source
}

pub fn emit(
    plan: &DispatchPlan<'_>, enums: &EnumDef, definitions: &BTreeMap<&str, &FuncDef>,
) -> Result<String, String> {
    let name = &plan.func.name;
    let param = &plan.param;
    let period = "optInTimePeriod";
    let identity = plan.identity.as_ref().ok_or("missing MA identity path")?;
    let [(_, input)] = identity.pairs.as_slice() else { return Err("unsupported dispatch identity".into()) };
    let predicate = crate::pointwise::expression(&identity.condition)?;
    let mut lookbacks = String::new();
    let mut states = String::new();
    let mut batches = String::new();
    for arm in &plan.arms {
        if !arm.supported { return Err(format!("unsupported stream arm {}", arm.label)); }
        let member = enums.variants.iter().find(|member|
            arm.label == member.c_name || arm.label == format!("{}_{}", enums.name, member.name))
            .ok_or_else(|| format!("unknown MA enum case {}", arm.label))?.name.to_lowercase();
        let child = arm.callee.to_uppercase();
        let args = arm.opt_args.iter().map(crate::pointwise::expression).collect::<Result<Vec<_>, _>>()?;
        let definition = definitions.get(child.as_str()).ok_or_else(|| format!("unknown callee {child}"))?;
        if definition.optional_inputs.len() != args.len() {
            return Err(format!("unexpected {child} dispatch signature"));
        }
        let labeled = crate::swift_api::joined(definition.optional_inputs.iter().zip(&args)
            .map(|(option, arg)| format!("{}: {arg}", option.name)));
        let (state, projection) = match arm.out_map.as_slice() {
            [OutSlot::Forward(0)] => (format!("{child}Kernel"), ""),
            [OutSlot::Forward(0), OutSlot::Discard] if child == "MAMA" => ("MAMAPrimary".into(), ".mama"),
            _ => return Err(format!("unsupported {child} dispatch output map")),
        };
        writeln!(lookbacks, "        case .{member}: context.resolved{child}Lookback({})", args.join(", ")).unwrap();
        let tape = if matches!(child.as_str(), "ALMA" | "HMA" | "KAMA" | "SMA" | "TRIMA" | "VIDYA" | "WMA" | "ZLEMA") {
            ", sharesPrices: sharesPrices"
        } else { "" };
        writeln!(states, "        case .{member}: {state}(context: context, {labeled}{tape})").unwrap();
        writeln!(batches, "        case .{member}: {child}Kernel.batch(context: context, {input}: {input}, {labeled}, range: range){projection}").unwrap();
    }
    Ok(format!(r#"
// The caller supplies validated options. Stream indices start at the seed;
// a ranged Batch Calculation retains the callee's original input indices.
struct {name}Kernel: TapeBackedAverage {{
    private var state: any MovingAverageKernel

    init(context: CalculationContext, {period}: Int, {param} selection: MovingAverageType, sharesPrices: Bool = false) {{
        let {param} = selection.resolvingDefault(as: .sma)
        if {predicate} {{
            state = IdentityAverage()
            return
        }}
        state = switch {param} {{
{states}        case .disabled, .default: preconditionFailure("MA selection resolved before dispatch")
        }}
    }}

    static func lookback(context: CalculationContext, {period}: Int, {param} selection: MovingAverageType) -> Int {{
        let {param} = selection.resolvingDefault(as: .sma)
        if {predicate} {{ return 0 }}
        return switch {param} {{
{lookbacks}        case .disabled, .default: preconditionFailure("MA selection resolved before dispatch")
        }}
    }}

    static func batch(
        context: CalculationContext, {input}: [Double], {period}: Int, {param} selection: MovingAverageType,
        range: ClosedRange<Int>
    ) -> [Double] {{
        let {param} = selection.resolvingDefault(as: .sma)
        if {predicate} {{ return Array({input}[range]) }}
        return switch {param} {{
{batches}        case .disabled, .default: preconditionFailure("MA selection resolved before dispatch")
        }}
    }}

    mutating func update(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double? {{
        state.update(inReal: inReal, index: index, tape: tape)
    }}

    func peek(inReal: Double, index: Int, tape: RollingWindow<Double>?) -> Double {{
        state.peek(inReal: inReal, index: index, tape: tape)
    }}
}}
"#))
}

// A single-input average with equivalent arithmetic in Batch and Stream can
// run the same transition after anchoring it at the requested seed.
pub fn replay(function: &ta_codegen_lib::ir::FuncDef) -> Result<String, String> {
    let name = &function.name;
    let options = function.optional_inputs.iter().map(|option| {
        use ta_codegen_lib::ir::ParamType;
        let ty = match option.param_type {
            ParamType::Real => "Double",
            ParamType::Integer => "Int",
            _ => return Err("unsupported replay option"),
        };
        Ok(format!(", {}: {ty}", option.name))
    }).collect::<Result<String, _>>()?;
    let labeled = function.optional_inputs.iter().map(|opt| format!(", {}: {}", opt.name, opt.name)).collect::<String>();
    let positional = crate::swift_api::joined(function.optional_inputs.iter().map(|opt| opt.name.clone()));
    Ok(format!(r#"
extension {name}Kernel {{
    static func batch(context: CalculationContext, inReal: [Double]{options}, range: ClosedRange<Int>) -> [Double] {{
        var kernel = Self(context: context{labeled})
        return kernel.replay(inReal, range: range, lookback: context.resolved{name}Lookback({positional}))
    }}
}}
"#))
}
