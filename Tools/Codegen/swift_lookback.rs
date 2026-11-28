// Child lookbacks use the same immutable context and resolved options as
// the parent kernel. Validation remains in the generated public lookback.
use ta_codegen_lib::backends::builtins::unstable_level_counts;
use ta_codegen_lib::helper_registry::{try_inline_expr, HelperRegistry};
use ta_codegen_lib::ir::{Expr, Statement, VarType};

pub fn body(statements: &[Statement], indent: &str, helpers: &HelperRegistry) -> Result<String, String> {
    let mut source = String::new();
    for statement in statements {
        match statement {
            Statement::Comment(_) => {},
            Statement::Block { body: inner } => source.push_str(&body(inner, indent, helpers)?),
            Statement::VarDecl { var_type, name, init } => {
                let ty = match var_type {
                    VarType::Integer | VarType::Index => "Int",
                    VarType::Real => "Double",
                    _ => return Err(format!("unsupported Lookback variable type {var_type:?}")),
                };
                let binding = if assigned_in_branch(statements, name, false) { "var" } else { "let" };
                source.push_str(&format!("{indent}{binding} {name}: {ty}"));
                if let Some(value) = init {
                    source.push_str(&format!(" = {}", expression(value, helpers)?));
                }
                source.push('\n');
            },
            Statement::Assign { target: Expr::Var(name), value, compound: false } => {
                source.push_str(&format!("{indent}{name} = {}\n", expression(value, helpers)?));
            },
            Statement::Return { value: Some(value) } => {
                source.push_str(&format!("{indent}return {}\n", expression(value, helpers)?));
            },
            Statement::If { condition, then_body, else_body, .. } => {
                let condition = expression(condition, helpers)?;
                let nested = format!("{indent}    ");
                source.push_str(&format!("{indent}if {condition} {{\n{}", body(then_body, &nested, helpers)?));
                if !else_body.is_empty() {
                    source.push_str(&format!("{indent}}} else {{\n{}", body(else_body, &nested, helpers)?));
                }
                source.push_str(&format!("{indent}}}\n"));
            },
            _ => return Err(format!("unsupported Lookback statement {statement:?}")),
        }
    }
    Ok(source)
}

// Local variables assigned conditionally can be initialized on the main
// path and then updated inside a branch.
fn assigned_in_branch(statements: &[Statement], name: &str, in_branch: bool) -> bool {
    statements.iter().any(|statement| match statement {
        Statement::Assign { target: Expr::Var(target), .. } => in_branch && target == name,
        Statement::If { then_body, else_body, .. } =>
            assigned_in_branch(then_body, name, true) || assigned_in_branch(else_body, name, true),
        Statement::Block { body } => assigned_in_branch(body, name, in_branch),
        _ => false,
    })
}

fn expression(value: &Expr, helpers: &HelperRegistry) -> Result<String, String> {
    crate::pointwise::expression(&bind_settings(value, helpers)?)
}

fn bind_settings(value: &Expr, helpers: &HelperRegistry) -> Result<Expr, String> {
    let bind = |value| bind_settings(value, helpers);
    Ok(match value {
        Expr::FuncCall(name, args) if name.ends_with("_lookback") => {
            let child = name.trim_end_matches("_lookback").to_uppercase();
            let arguments = args.iter().map(|arg| expression(arg, helpers))
                .collect::<Result<Vec<_>, _>>()?.join(", ");
            Expr::Var(format!("resolved{child}Lookback({arguments})"))
        },
        Expr::FuncCall(name, args) if name == "UNSTABLE_PERIOD" => {
            let Some(Expr::Var(id)) = args.first() else {
                return Err("expected an unstable-period ID".into());
            };
            let id = id.strip_prefix("FUNC_UNST_").ok_or("invalid unstable-period ID")?;
            let member = unstable_member(id);
            let counts = unstable_level_counts(args).ok_or("expected an automatic count")?;
            let [count4, count8] = counts.as_slice() else {
                return Err("expected two automatic stabilization levels".into());
            };
            let count4 = expression(count4, helpers)?;
            let count8 = expression(count8, helpers)?;
            Expr::Var(format!("resolvedStabilization(for: .{member}, precision4: {count4}, precision8: {count8})"))
        },
        Expr::FuncCall(name, args) if name == "UNSTABLE_AUTO" => {
            let [Expr::Var(id), offset] = args.as_slice() else {
                return Err("expected an unstable-period ID and automatic offset".into());
            };
            let id = id.strip_prefix("FUNC_UNST_").ok_or("invalid unstable-period ID")?;
            let member = unstable_member(id);
            let offset = expression(offset, helpers)?;
            Expr::Var(format!("resolvedAutomaticOffset(for: .{member}, offset: {offset})"))
        },
        Expr::Var(name) => crate::swift_kernel::candle::setting_property(name, "avgPeriod")
            .map_or_else(|| value.clone(), |setting| Expr::Var(format!("candleSettings.{setting}.averagePeriod"))),
        Expr::FuncCall(name, args) if matches!(name.as_str(), "min" | "max") => {
            let arguments = args.iter().map(|arg| expression(arg, helpers))
                .collect::<Result<Vec<_>, _>>()?.join(", ");
            Expr::Var(format!("Swift.{name}({arguments})"))
        },
        Expr::FuncCall(name, args) => {
            if let Some(inlined) = helpers.get(name).and_then(|helper| try_inline_expr(helper, args)) {
                return bind(&inlined);
            }
            Expr::FuncCall(name.clone(), args.iter().map(bind).collect::<Result<_, _>>()?)
        },
        Expr::BinOp(left, op, right) => Expr::BinOp(
            Box::new(bind(left)?), op.clone(), Box::new(bind(right)?),
        ),
        Expr::Ternary(condition, yes, no) => Expr::Ternary(
            Box::new(bind(condition)?), Box::new(bind(yes)?), Box::new(bind(no)?),
        ),
        Expr::Neg(value) => Expr::Neg(Box::new(bind(value)?)),
        Expr::Not(value) => Expr::Not(Box::new(bind(value)?)),
        Expr::Cast(ty, value) => Expr::Cast(ty.clone(), Box::new(bind(value)?)),
        _ => value.clone(),
    })
}

/// Convert the pinned C enum's suffix to its Swift case.
pub fn unstable_member(id: &str) -> String {
    let mut words = id.split('_').map(str::to_ascii_lowercase);
    let mut member = words.next().unwrap_or_default();
    for word in words {
        let mut letters = word.chars();
        member.extend(letters.next().map(|letter| letter.to_ascii_uppercase()));
        member.extend(letters);
    }
    member
}
