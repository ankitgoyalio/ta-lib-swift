// Loopless, single-child Composed plans. The pinned plans for STDDEV and
// ADXR differ only in how far back the child starts and which child outputs
// the combine reads. Producer and multi-child plans can extend this lowering.
use std::collections::BTreeSet;

use ta_codegen_lib::ir::{BinOp, Expr, FuncDef, ParamType, Statement};
use ta_codegen_lib::streaming::{ComposedPlan, SubCallStep, UpdateStep};

use crate::pointwise::expression;

pub fn emit(plan: &ComposedPlan<'_>, child: &FuncDef) -> Result<String, String> {
    let function = plan.func;
    let [sub] = plan.subs.as_slice() else { return Err("expected one composed child".into()) };
    let [UpdateStep::Sub { sub_idx: 0 }, UpdateStep::Map { tail_idx }] = plan.steps.as_slice() else {
        return Err("expected one child followed by one combine map".into());
    };
    let [output] = function.outputs.as_slice() else { return Err("expected one composed output".into()) };
    let [series] = sub.dsts.as_slice() else { return Err("expected one child output".into()) };
    if plan.producer.is_some() || !plan.map_state.is_empty()
        || child.outputs.len() != 1 || child.outputs[0].param_type != ParamType::Real
        || output.param_type != ParamType::Real
        || child.inputs.len() != sub.srcs.len()
        || child.optional_inputs.len() != sub.opt_args.len()
        || sub.e_arg != Expr::Var("endIdx".into())
        || !sub.srcs.iter().all(|source| function.inputs.iter().any(|input| input.name == *source))
    {
        return Err("unsupported composed inputs, output or alignment".into());
    }
    let lag = match plan.sub_lag_rings.as_slice() {
        [] => None,
        [ring] if ring.series == *series => Some(&ring.lag),
        _ => return Err("expected at most one child output lag".into()),
    };
    let start = Expr::Var("startIdx".into());
    let expected_start = match lag {
        Some(expr) => Expr::BinOp(Box::new(start), BinOp::Sub, Box::new(expr.clone())),
        None => start,
    };
    if sub.s_arg != expected_start {
        return Err("child start must align with the composed output and its lag".into());
    }

    let options = function.optional_inputs.iter().map(|option| {
        swift_type(&option.param_type).map(|ty| (option.name.as_str(), ty))
    }).collect::<Result<Vec<_>, _>>()?;
    let mut map_names = BTreeSet::new();
    let combine = map(&plan.tail[*tail_idx], &output.name, series, lag, "        ", &mut map_names)?;
    if !map_names.iter().all(|name| options.iter().any(|(option, _)| name == option)) {
        return Err("composed map depends on a non-parameter variable".into());
    }
    let option_decls = options.iter().map(|(name, ty)| format!(", {name}: {ty}"))
        .collect::<String>();
    let map_options = options.iter().filter(|(name, _)| map_names.contains(*name));
    let map_decls = map_options.clone().map(|(name, ty)| format!(", {name}: {ty}"))
        .collect::<String>();
    let option_fields = map_options.clone().map(|(name, ty)| format!("    private let {name}: {ty}\n"))
        .collect::<String>();
    let assign_options = map_options.clone().map(|(name, _)| format!("        self.{name} = {name}\n"))
        .collect::<String>();
    let option_values = map_options.map(|(name, _)| format!(", {name}: {name}"))
        .collect::<String>();
    let input_decls = function.inputs.iter().map(|input| format!("{}: Double", input.name))
        .collect::<Vec<_>>().join(", ");
    let batch_decls = function.inputs.iter().map(|input| format!("{}: [Double]", input.name))
        .collect::<Vec<_>>().join(", ");
    let input_args = child.inputs.iter().zip(&sub.srcs).map(|(formal, actual)| {
        format!(", {}: {actual}", formal.name)
    }).collect::<String>();
    let child_args = option_arguments(child, sub)?;
    let child_kernel = format!("{}Kernel", child.name);
    let lag_expr = lag.map(expression).transpose()?;
    let (lag_storage, initialize_lag, combine_params, batch_start, batch_args, peek_args, update_args) =
        if let Some(lag) = lag_expr {
            (
                "    private var lagged: RollingWindow<Double>\n",
                format!("        lagged = RollingWindow(capacity: {lag})\n"),
                ", previous: Double",
                format!("        let lag = {lag}\n        let childRange = (range.lowerBound - lag)...range.upperBound\n"),
                "values[index + lag], previous: values[index]",
                "current, previous: lagged[0]",
                "current, previous: previous",
            )
        } else {
            ("", String::new(), "", "        let childRange = range\n".into(), "values[index]", "current", "current")
        };
    let update = if lag.is_some() {
        r#"        let previous = lagged.count == lagged.capacity ? lagged[0] : nil
        lagged.append(current)
        guard let previous else { return nil }
"#
    } else {
        ""
    };
    let name = &function.name;
    let observation_args = input_args.trim_start_matches(", ");
    Ok(format!(
        r#"struct {name}Kernel: Sendable {{
    private var child: {child_kernel}
{lag_storage}{option_fields}
    init(context: CalculationContext{option_decls}) {{
        child = {child_kernel}(context: context{child_args})
{initialize_lag}{assign_options}    }}

    static func batch(
        context: CalculationContext, {batch_decls}{option_decls},
        range: ClosedRange<Int>
    ) -> [Double] {{
{batch_start}        let values = {child_kernel}.batch(
            context: context{input_args}{child_args}, range: childRange
        )
        return (0..<range.count).map {{ index in
            combine({batch_args}{option_values})
        }}
    }}

    func peek({input_decls}, index: Int) -> Double {{
        let current = child.peek({observation_args}, index: index)
        return Self.combine({peek_args}{option_values})
    }}

    mutating func update({input_decls}, index: Int) -> Double? {{
        guard let current = child.update({observation_args}, index: index) else {{ return nil }}
{update}        return Self.combine({update_args}{option_values})
    }}

    private static func combine(_ current: Double{combine_params}{map_decls}) -> Double {{
{combine}    }}
}}
"#,
    ))
}

fn swift_type(ty: &ParamType) -> Result<&'static str, String> {
    match ty {
        ParamType::Integer => Ok("Int"),
        ParamType::Real => Ok("Double"),
        _ => Err("unsupported composed parameter type".into()),
    }
}

fn option_arguments(child: &FuncDef, sub: &SubCallStep) -> Result<String, String> {
    child.optional_inputs.iter().zip(&sub.opt_args).map(|(option, value)| {
        Ok(format!(", {}: {}", option.name, expression(value)?))
    }).collect()
}

fn map(
    statement: &Statement, output: &str, series: &str, lag: Option<&Expr>,
    indent: &str, names: &mut BTreeSet<String>,
) -> Result<String, String> {
    match statement {
        Statement::If { condition, then_body, else_body, .. } => {
            let then_body = executable(then_body);
            let [yes] = then_body.as_slice() else {
                return Err("unsupported composed true branch".into());
            };
            let else_body = executable(else_body);
            let [no] = else_body.as_slice() else {
                return Err("unsupported composed false branch".into());
            };
            let condition = project(condition, names, &|_, _| Err("series in map condition".into()))?;
            let condition = expression(&condition)?;
            let nested = format!("{indent}    ");
            Ok(format!("{indent}if {condition} {{\n{}{indent}}} else {{\n{}{indent}}}\n",
                map(yes, output, series, lag, &nested, names)?, map(no, output, series, lag, &nested, names)?))
        }
        Statement::ForC { init, body, .. } => {
            let Statement::Assign { target: cursor @ Expr::Var(_), value: Expr::IntLiteral(0), .. }
                = init.as_ref() else { return Err("unsupported composed cursor".into()) };
            let items = executable(body);
            let [Statement::Assign { target: Expr::ArrayAccess(target, index), value, .. }] =
                items.as_slice() else { return Err("unsupported composed map body".into()) };
            if target != output || index.as_ref() != cursor {
                return Err("composed map does not write the current output".into());
            }
            let value = project(value, names, &|name, index| {
                if name != series { return Err(format!("unexpected composed series {name}")); }
                match lag {
                    None if index == cursor => Ok("current"),
                    Some(_) if index == cursor => Ok("previous"),
                    Some(lag) if index == &Expr::BinOp(
                        Box::new(cursor.clone()), BinOp::Add, Box::new(lag.clone()),
                    ) => Ok("current"),
                    _ => Err(format!("unsupported composed series index {index:?}")),
                }
            })?;
            let value = expression(&value)?;
            Ok(format!("{indent}return {value}\n"))
        }
        _ => Err("unsupported composed map statement".into()),
    }
}

fn executable(body: &[Statement]) -> Vec<&Statement> {
    body.iter().filter(|stmt| !matches!(stmt, Statement::Comment(_))).collect()
}

// Replace only the cursor-relative series reads. The common Swift
// expression renderer handles numeric operators, calls, and casts.
fn project(
    expr: &Expr, names: &mut BTreeSet<String>,
    series: &impl Fn(&str, &Expr) -> Result<&'static str, String>,
) -> Result<Expr, String> {
    Ok(match expr {
        Expr::Var(name) => {
            names.insert(name.clone());
            expr.clone()
        }
        Expr::Literal(_) | Expr::IntLiteral(_) => expr.clone(),
        Expr::ArrayAccess(name, index) => Expr::Var(series(name, index)?.into()),
        Expr::BinOp(left, op, right) => Expr::BinOp(
            Box::new(project(left, names, series)?),
            op.clone(),
            Box::new(project(right, names, series)?),
        ),
        // The pinned C backend expands TA_ROUND_POS to the identity.
        Expr::FuncCall(name, args) if name == "ta_round_pos" && args.len() == 1 =>
            project(&args[0], names, series)?,
        Expr::FuncCall(name, args) => Expr::FuncCall(
            name.clone(),
            args.iter().map(|arg| project(arg, names, series)).collect::<Result<_, _>>()?,
        ),
        _ => return Err(format!("unsupported composed expression {expr:?}")),
    })
}
