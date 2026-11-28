// Child lookbacks use the same immutable context and resolved options as
// the parent kernel. Validation remains in the generated public lookback.
use ta_codegen_lib::ir::{Expr, Statement};

pub fn body(statements: &[Statement], indent: &str) -> Result<String, String> {
    let mut source = String::new();
    for statement in statements {
        match statement {
            Statement::Comment(_) => {},
            Statement::Block { body: inner } => source.push_str(&body(inner, indent)?),
            Statement::Return { value: Some(value) } => {
                source.push_str(&format!("{indent}return {}\n", expression(value)?));
            },
            Statement::If { condition, then_body, else_body, .. } => {
                let condition = expression(condition)?;
                let nested = format!("{indent}    ");
                source.push_str(&format!("{indent}if {condition} {{\n{}", body(then_body, &nested)?));
                if !else_body.is_empty() {
                    source.push_str(&format!("{indent}}} else {{\n{}", body(else_body, &nested)?));
                }
                source.push_str(&format!("{indent}}}\n"));
            },
            _ => return Err(format!("unsupported Lookback statement {statement:?}")),
        }
    }
    Ok(source)
}

fn expression(value: &Expr) -> Result<String, String> {
    crate::pointwise::expression(&bind_children(value)?)
}

fn bind_children(value: &Expr) -> Result<Expr, String> {
    Ok(match value {
        Expr::FuncCall(name, args) if name.ends_with("_lookback") => {
            let child = name.trim_end_matches("_lookback").to_uppercase();
            let arguments = args.iter().map(expression).collect::<Result<Vec<_>, _>>()?.join(", ");
            Expr::Var(format!("resolved{child}Lookback({arguments})"))
        },
        Expr::Var(name) => crate::swift_kernel::candle::setting_property(name, "avgPeriod")
            .map_or_else(|| value.clone(), |setting| Expr::Var(format!("candleSettings.{setting}.averagePeriod"))),
        Expr::FuncCall(name, args) if matches!(name.as_str(), "min" | "max") => {
            let arguments = args.iter().map(expression).collect::<Result<Vec<_>, _>>()?.join(", ");
            Expr::Var(format!("Swift.{name}({arguments})"))
        },
        Expr::BinOp(left, op, right) => Expr::BinOp(
            Box::new(bind_children(left)?), op.clone(), Box::new(bind_children(right)?),
        ),
        _ => value.clone(),
    })
}
