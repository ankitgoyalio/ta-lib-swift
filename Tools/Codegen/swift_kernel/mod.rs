pub mod candle;
pub mod candle_kernel;
mod candle_stream;
pub mod cdldoji;

use std::fmt::Write;
use ta_codegen_lib::ir::{BinOp, Expr, FuncDef, ParamType, Statement, VarType};
use ta_codegen_lib::streaming::StreamModel;

pub fn batch(function: &FuncDef, model: &StreamModel<'_>, state: &str) -> String {
    let mut source = String::new();
    let mut started = false;
    for statement in &function.body {
        // The Swift wrapper supplies an already-clamped, nonempty output range.
        // Begin the kernel at the first write to the running state.
        started |= matches!(statement,
            Statement::Assign { target: Expr::Var(name), .. } if name == state);
        if started {
            render(&mut source, statement, model, None, 1);
        }
    }
    assert!(started, "running state was never initialized");
    writeln!(source, "    return {state}").unwrap();
    source
}

pub fn step(model: &StreamModel<'_>, state: &str, trailing: &str) -> String {
    let [output] = model.func.outputs.as_slice() else { panic!("expected one stream output") };
    let output_type = match output.param_type {
        ParamType::Integer => "Int",
        ParamType::Real => "Double",
        ref unsupported => panic!("unsupported stream output: {unsupported:?}"),
    };
    let mut source = format!("    var {state} = total\n    var output: {output_type}\n");
    for (name, kind) in &model.temps {
        writeln!(source, "    var {name}: {}", swift_type(kind)).unwrap();
    }
    for statement in &model.steady_stmts {
        render(&mut source, statement, model, Some(trailing), 1);
    }
    writeln!(source, "    return ({state}, output)").unwrap();
    source
}

fn render(
    source: &mut String, statement: &Statement, model: &StreamModel<'_>,
    trailing: Option<&str>, depth: usize,
) {
    let indent = "    ".repeat(depth);
    let expr = |value: &Expr| expression(value, model, trailing);
    let block = |body: &[Statement], source: &mut String| {
        for statement in body {
            render(source, statement, model, trailing, depth + 1);
        }
    };
    match statement {
        // The wrapper owns offset/count and controls how each output is stored.
        Statement::Comment(_) | Statement::UnrollHint { .. } => {}
        Statement::Assign { target: Expr::PointerDeref(name), .. }
            if matches!(name.as_str(), "outBegIdx" | "outNBElement") => {}
        Statement::Return { value: Some(Expr::Var(name)) } if name == "SUCCESS" => {}
        Statement::Assign { target: Expr::Var(name), .. }
            if model.out_index_vars.contains(name)
                || trailing.is_some_and(|index| name == index || name == &model.cursor) => {}
        Statement::Assign { target: Expr::ArrayAccess(name, _), value, .. }
            if model.outputs.contains(name) =>
        {
            let value = expr(value);
            if trailing.is_some() {
                writeln!(source, "{indent}output = {value}").unwrap();
            } else {
                writeln!(source, "{indent}emit({value})").unwrap();
            }
        }
        Statement::Assign { target, value, compound } => {
            let target_text = expr(target);
            if *compound {
                if let Expr::BinOp(left, op @ (BinOp::Add | BinOp::Sub), right) = value {
                    if left.as_ref() == target {
                        writeln!(source, "{indent}{target_text} {}= {}", binary(op), expr(right))
                            .unwrap();
                        return;
                    }
                }
            }
            writeln!(source, "{indent}{target_text} = {}", expr(value)).unwrap();
        }
        Statement::DoWhile { condition, body } => {
            writeln!(source, "{indent}repeat {{").unwrap();
            block(body, source);
            writeln!(source, "{indent}}} while {}", expr(condition)).unwrap();
        }
        Statement::While { condition, body } => {
            writeln!(source, "{indent}while {} {{", expr(condition)).unwrap();
            block(body, source);
            writeln!(source, "{indent}}}").unwrap();
        }
        Statement::If { condition, then_body, else_body, .. } => {
            writeln!(source, "{indent}if {} {{", expr(condition)).unwrap();
            block(then_body, source);
            if !else_body.is_empty() {
                writeln!(source, "{indent}}} else {{").unwrap();
                block(else_body, source);
            }
            writeln!(source, "{indent}}}").unwrap();
        }
        unsupported => panic!("unsupported Swift statement: {unsupported:?}"),
    }
}

fn expression(value: &Expr, model: &StreamModel<'_>, trailing: Option<&str>) -> String {
    let expr = |value: &Expr| expression(value, model, trailing);
    match value {
        Expr::Var(name) => name.clone(),
        Expr::FuncCall(name, args) => cdldoji::candle_expression(name, args, expr),
        Expr::IntLiteral(value) => value.to_string(),
        Expr::Literal(value) => format!("{value:?}"),
        Expr::ArrayAccess(input, index) => {
            if let Some(trailing) = trailing {
                match index.as_ref() {
                    Expr::Var(name) if name == &model.cursor && model.bar_inputs.contains(input) => {
                        if model.bar_inputs.len() == 1 { "incoming".into() } else { input.clone() }
                    }
                    Expr::Var(name) if name == trailing && model.rings().iter().any(|ring|
                        ring.var == trailing && ring.arrays.contains(input)) => "outgoing".into(),
                    _ => panic!("unsupported Swift stream access: {value:?}"),
                }
            } else {
                format!("{input}[{}]", expr(index))
            }
        }
        Expr::BinOp(left, op, right) => format!("({} {} {})", expr(left), binary(op), expr(right)),
        Expr::Cast(VarType::Real, value) if matches!(value.as_ref(), Expr::ArrayAccess(..)) => expr(value),
        Expr::Cast(kind, value) => format!("{}({})", swift_type(kind), expr(value)),
        unsupported => panic!("unsupported Swift expression: {unsupported:?}"),
    }
}

pub(crate) fn binary(op: &BinOp) -> &'static str {
    match op {
        BinOp::Add => "+",
        BinOp::Sub => "-",
        BinOp::Mul => "*",
        BinOp::Div => "/",
        BinOp::Less => "<",
        BinOp::LessEq => "<=",
        BinOp::Greater => ">",
        BinOp::GreaterEq => ">=",
        unsupported => panic!("unsupported Swift operator: {unsupported:?}"),
    }
}

fn swift_type(kind: &VarType) -> &'static str {
    match kind {
        VarType::Real => "Double",
        VarType::Index | VarType::Integer => "Int",
        unsupported => panic!("unsupported Swift variable type: {unsupported:?}"),
    }
}
