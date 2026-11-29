// A Loop with no state or lag evaluates the same per-observation expression
// in the batch walker and stream transition. Keep those expressions in the IR.
use ta_codegen_lib::backends::fma::{self, FmaCtx};
use ta_codegen_lib::helper_registry::{try_inline_expr, HelperRegistry};
use ta_codegen_lib::ir::{BinOp, Expr, FuncDef, Lang, ParamType, Statement, Tier, VarType};
use ta_codegen_lib::streaming::StreamModel;

pub fn emit(function: &FuncDef, model: &StreamModel<'_>, helpers: &HelperRegistry) -> Result<String, String> {
    let [output] = function.outputs.as_slice() else { return Err("pointwise lowering requires one output".into()) };
    if !model.state.is_empty() || !model.lags.is_empty() || !model.temps.is_empty()
        || !model.rings().is_empty() || !model.windows().is_empty() || !model.circs().is_empty()
        || model.extrema().is_some() || model.identity.is_some() || model.parity.is_some()
        || function.has_explicit_private || !function.optional_inputs.is_empty()
        || [Tier::Batch, Tier::Stream].iter().any(|tier| function.resolve_alt(*tier, Lang::C).is_some())
        || function.inputs.iter().any(|input| input.param_type != ParamType::Real)
    {
        return Err("pointwise lowering requires equivalent stateless Batch and Stream loops".into());
    }
    let mut result = None;
    for statement in flattened(&model.steady_stmts) {
        match statement {
            Statement::Comment(_) | Statement::UnrollHint { .. } => {}
            Statement::Assign { target: Expr::Var(name), .. }
                if name == &model.cursor || model.out_index_vars.contains(name) => {}
            Statement::Assign { target: Expr::ArrayAccess(name, _), value, .. }
                if name == &output.name && result.is_none() => { result = Some(value); }
            unsupported => return Err(format!("unsupported pointwise transition {unsupported:?}")),
        }
    }
    let result = result.ok_or("missing pointwise output")?;
    let vars = fma::build_fma_var_sets(&function.body, &function.outputs, &[&model.cursor]);
    let result = render(result, Some(&model.cursor), Some(helpers), Some(&vars.view()))?;
    let name = &function.name;
    let value_type = swift_type(&output.param_type)?;
    let array_args = crate::swift_api::joined(function.inputs.iter().map(|i| format!("{}: [Double]", i.name)));
    let scalar_args = crate::swift_api::joined(function.inputs.iter().map(|i| format!("{}: Double", i.name)));
    let arrays_at_index = crate::swift_api::joined(function.inputs.iter().map(|i| format!("{}: {}[index]", i.name, i.name)));
    let scalars = crate::swift_api::joined(function.inputs.iter().map(|i| format!("{}: {}", i.name, i.name)));
    Ok(format!(r#"
struct {name}Kernel: Sendable {{
    init(context: CalculationContext) {{}}

    static func batch(context: CalculationContext, {array_args}, range: ClosedRange<Int>) -> [{value_type}] {{
        range.map {{ index in evaluate({arrays_at_index}) }}
    }}

    func peek({scalar_args}, index: Int) -> {value_type} {{
        Self.evaluate({scalars})
    }}

    mutating func update({scalar_args}, index: Int) -> {value_type}? {{
        peek({scalars}, index: index)
    }}

    private static func evaluate({scalar_args}) -> {value_type} {{
        {result}
    }}
}}
"#))
}

fn flattened(statements: &[Statement]) -> Vec<&Statement> {
    let mut flat = Vec::new();
    for statement in statements {
        match statement {
            Statement::Block { body } => flat.extend(flattened(body)),
            _ => flat.push(statement),
        }
    }
    flat
}

fn swift_type(ty: &ParamType) -> Result<&'static str, String> {
    match ty {
        ParamType::Real => Ok("Double"),
        ParamType::Integer => Ok("Int"),
        _ => Err(format!("unsupported type {ty:?}")),
    }
}

pub fn expression(value: &Expr) -> Result<String, String> {
    render(value, None, None, None)
}

pub fn render(
    value: &Expr, cursor: Option<&str>, helpers: Option<&HelperRegistry>, fusion: Option<&FmaCtx<'_>>,
) -> Result<String, String> {
    let expr = |value: &Expr| render(value, cursor, helpers, fusion);
    Ok(match value {
        Expr::Literal(value) => format!("{value:?}"),
        Expr::IntLiteral(value) => value.to_string(),
        Expr::Var(name) if name.starts_with("TA_MAType_") || name.starts_with("MAType_") =>
            format!(".{}", name.trim_start_matches("TA_").trim_start_matches("MAType_").to_lowercase()),
        Expr::Var(name) => name.clone(),
        Expr::ArrayAccess(name, index) if cursor.is_some() => {
            if matches!(&**index, Expr::Var(index) if Some(index.as_str()) == cursor) {
                name.clone()
            } else {
                return Err(format!("non-current input in pointwise transition: {value:?}"));
            }
        }
        Expr::ArrayAccess(name, index) => format!("{name}[{}]", expr(index)?),
        Expr::BinOp(left, op, right) => {
            if let Some((a, b, addend)) = fusion.and_then(|ctx| fma::fuse_operands(left, op, right, ctx)) {
                format!("({}).addingProduct({}, {})", expr(addend)?, expr(a)?, expr(b)?)
            } else {
                format!("({} {} {})", expr(left)?, binary(op), expr(right)?)
            }
        }
        Expr::Neg(value) => format!("(-{})", expr(value)?),
        Expr::Not(value) => format!("(!{})", expr(value)?),
        Expr::Ternary(condition, yes, no) => format!("({} ? {} : {})", expr(condition)?, expr(yes)?, expr(no)?),
        Expr::Cast(VarType::Real, value) if matches!(&**value, Expr::ArrayAccess(..)) && cursor.is_some() => expr(value)?,
        Expr::Cast(VarType::Real, value) => format!("Double({})", expr(value)?),
        Expr::Cast(VarType::Integer | VarType::Index, value) => format!("Int({})", expr(value)?),
        Expr::FuncCall(name, args) => {
            if let Some(inlined) = helpers.and_then(|helpers| helpers.get(name)).and_then(|helper| try_inline_expr(helper, args)) {
                return expr(&inlined);
            }
            let function = match name.as_str() {
                "acos" | "asin" | "atan" | "ceil" | "cos" | "cosh" | "exp" | "floor" | "log"
                | "log10" | "sin" | "sinh" | "sqrt" | "tan" | "tanh" => format!("Darwin.{name}"),
                _ => return Err(format!("unsupported function call {name}")),
            };
            let args = args.iter().map(expr).collect::<Result<Vec<_>, _>>()?.join(", ");
            format!("{function}({args})")
        }
        _ => return Err(format!("unsupported Swift expression {value:?}")),
    })
}

fn binary(op: &BinOp) -> &'static str {
    match op {
        BinOp::Add => "+", BinOp::Sub => "-", BinOp::Mul => "*", BinOp::Div => "/",
        BinOp::Mod => "%", BinOp::Less => "<", BinOp::LessEq => "<=", BinOp::Greater => ">",
        BinOp::GreaterEq => ">=", BinOp::Eq => "==", BinOp::NotEq => "!=", BinOp::And => "&&",
        BinOp::Or => "||", BinOp::Shl => "<<", BinOp::Shr => ">>", BinOp::BitwiseAnd => "&",
        BinOp::BitwiseOr => "|", BinOp::BitwiseXor => "^",
    }
}
