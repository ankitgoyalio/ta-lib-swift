//! Lower the pinned C candle Loop: replay its ordered seed and batch body, then
//! carry only analyzer-selected scalars, lag slots, and trailing range rings.

use std::fmt::Write;
use ta_codegen_lib::backends::fma::{self, FmaVarSets};
use ta_codegen_lib::ir::{BinOp, Expr, FuncDef, ParamType, Statement, VarType};
use ta_codegen_lib::streaming::{self, StreamModel};

use super::{candle, candle_stream};

pub fn lookback(function: &FuncDef, body: &[Statement], value: &Expr) -> String {
    Renderer::new(function, body, "candleSettings").expr(value)
}

pub fn emit(function: &FuncDef, model: &StreamModel<'_>) -> Result<String, String> {
    if function.outputs.len() != 1
        || function.outputs[0].name != "outInteger"
        || !matches!(function.outputs[0].param_type, ParamType::Integer)
        || function
            .inputs
            .iter()
            .map(|input| input.name.as_str())
            .collect::<Vec<_>>()
            != ["inOpen", "inHigh", "inLow", "inClose"]
        || function
            .optional_inputs
            .iter()
            .any(|input| !matches!(input.param_type, ParamType::Real))
        || model.identity.is_some()
        || model.parity.is_some()
        || model.extrema().is_some()
        || !model.windows().is_empty()
        || !model.circs().is_empty()
        || !model.out_feedback.is_empty()
    {
        return Err("unsupported candle Loop shape".into());
    }

    let name = &function.name;
    let options = &function.optional_inputs;
    let mut source = format!("\nprivate struct {name}Kernel: Sendable {{\n");
    let settings =
        !ta_codegen_lib::candle_settings::detect_candle_settings(&model.steady_stmts).is_empty();
    if settings {
        writeln!(source, "    private let candleSettings: CandleSettings").unwrap();
    }
    for option in options {
        writeln!(source, "    private let {}: Double", option.name).unwrap();
    }
    source.push_str(&candle_stream::fields(model));
    let option_list = options
        .iter()
        .map(|option| format!(", {}: Double", option.name))
        .collect::<String>();
    let option_args = options
        .iter()
        .map(|option| format!(", {0}: {0}", option.name))
        .collect::<String>();
    let inputs = "inOpen: [Double], inHigh: [Double], inLow: [Double], inClose: [Double]";
    let args = "inOpen: inOpen, inHigh: inHigh, inLow: inLow, inClose: inClose";
    let is_shared = std::ptr::eq(function.body.as_slice(), model.body);
    let capture_arg = if is_shared { ", capture: false" } else { "" };
    writeln!(source, "\n    static func batch(context: CalculationContext, {inputs}{option_list}, range: ClosedRange<Int>) -> [Int] {{").unwrap();
    writeln!(
        source,
        "        var values: [Int] = []\n        values.reserveCapacity(range.count)"
    )
    .unwrap();
    writeln!(source, "        _ = replay(context: context, {args}{option_args}, range: range{capture_arg}) {{ values.append($0) }}").unwrap();
    writeln!(source, "        return values\n    }}").unwrap();

    let open_runner = if is_shared { "replay" } else { "replayStream" };
    let capture_arg = if is_shared { ", capture: true" } else { "" };
    writeln!(source, "\n    static func open(context: CalculationContext, {inputs}{option_list}, range: ClosedRange<Int>, emit: (Int) -> Void) -> Self {{").unwrap();
    writeln!(source, "        {open_runner}(context: context, {args}{option_args}, range: range{capture_arg}, emit: emit){}\n    }}", if is_shared { "!" } else { "" }).unwrap();

    let mut emit_replay = |body: &[Statement],
                           method: &str,
                           captures: bool,
                           shared: bool|
     -> Result<(), String> {
        let capture_param = if shared { ", capture: Bool" } else { "" };
        let return_type = if shared {
            " -> Self?"
        } else if captures {
            " -> Self"
        } else {
            ""
        };
        writeln!(source, "\n    private static func {method}(context: CalculationContext, {inputs}{option_list}, range: ClosedRange<Int>{capture_param}, emit: (Int) -> Void){return_type} {{").unwrap();
        writeln!(
            source,
            "        let startIdx = range.lowerBound\n        let endIdx = range.upperBound"
        )
        .unwrap();
        let renderer = Renderer::new(function, body, "context.candleSettings");
        let mut in_prologue = true;
        for statement in body {
            match statement {
                Statement::VarDecl { name, .. }
                    if matches!(name.as_str(), "outIdx" | "lookbackTotal") => {}
                Statement::VarDecl { .. } => renderer.statement(&mut source, statement, 2)?,
                Statement::If {
                    condition: Expr::BinOp(start, BinOp::Greater, end),
                    ..
                } if in_prologue
                    && matches!((start.as_ref(), end.as_ref()), (Expr::Var(start), Expr::Var(end))
                        if start == "startIdx" && end == "endIdx") =>
                {
                    in_prologue = false;
                }
                _ if in_prologue => {}
                _ => renderer.statement(&mut source, statement, 2)?,
            }
        }
        if in_prologue {
            return Err("candle replay is missing the pinned clamped-range guard".into());
        }
        if shared {
            writeln!(source, "        guard capture else {{ return nil }}").unwrap();
        }
        if captures {
            let settings_arg = if settings {
                "candleSettings: context.candleSettings"
            } else {
                ""
            };
            let args = options
                .iter()
                .map(|option| format!("{0}: {0}", option.name));
            let args = (!settings_arg.is_empty())
                .then_some(settings_arg.to_string())
                .into_iter()
                .chain(args)
                .collect::<Vec<_>>()
                .join(", ");
            let capture = candle_stream::capture(model, |value| renderer.expr(value));
            writeln!(
                source,
                "        {} sp = Self({args})",
                if capture.is_empty() { "let" } else { "var" }
            )
            .unwrap();
            if !model.lags.is_empty() || !model.rings().is_empty() {
                writeln!(source, "        let historyCount = endIdx + 1").unwrap();
            }
            source.push_str(&capture);
            writeln!(source, "        return sp").unwrap();
        }
        writeln!(source, "    }}").unwrap();
        Ok(())
    };
    emit_replay(&function.body, "replay", is_shared, is_shared)?;
    if !is_shared {
        emit_replay(model.body, "replayStream", true, false)?;
    }

    let renderer = Renderer::new(function, model.body, "sp.candleSettings");
    let step = candle_stream::step(model);
    let bars = "inOpen: Double, inHigh: Double, inLow: Double, inClose: Double, index: Int";
    for (peek, statements) in [(false, &step.update), (true, &step.peek.body)] {
        let mut body = String::new();
        for statement in statements {
            renderer.statement(&mut body, statement, 2)?;
        }
        if peek && (!step.peek.shadows.is_empty() || !step.peek.slot_temps.is_empty()) {
            return Err("candle peek unexpectedly shadows a buffer slot".into());
        }
        if peek {
            writeln!(source, "\n    func peek({bars}) -> Int {{").unwrap();
            // The analyzer's peek pass drops dead writes, including ring pushes.
            if body.contains("sp.") {
                let writes_state = body
                    .lines()
                    .any(|line| line.trim_start().starts_with("sp."));
                writeln!(
                    source,
                    "        {} sp = self",
                    if writes_state { "var" } else { "let" }
                )
                .unwrap();
            }
        } else {
            writeln!(source, "\n    mutating func update({bars}) -> Int {{").unwrap();
            writeln!(source, "        Self.step(sp: &self, inOpen: inOpen, inHigh: inHigh, inLow: inLow, inClose: inClose)").unwrap();
            writeln!(source, "    }}").unwrap();
            writeln!(source, "\n    private static func step(sp: inout Self, inOpen: Double, inHigh: Double, inLow: Double, inClose: Double) -> Int {{").unwrap();
        }
        writeln!(source, "        var output: Int").unwrap();
        for (temp, ty) in streaming::temps_used(&model.temps, statements) {
            renderer.declaration(&mut source, &temp, &ty, None, 2)?;
        }
        source.push_str(&body);
        writeln!(source, "        return output\n    }}").unwrap();
    }
    writeln!(source, "}}").unwrap();
    Ok(source)
}

struct Renderer<'a> {
    fma: FmaVarSets,
    settings: &'a str,
}

impl<'a> Renderer<'a> {
    fn new(function: &FuncDef, body: &[Statement], settings: &'a str) -> Self {
        let mut fma = fma::build_fma_var_sets(body, &function.outputs, &fma::INDEX_PARAM_SEEDS);
        for input in &function.inputs {
            fma.real_vars.insert(input.name.clone());
        }
        for input in &function.optional_inputs {
            fma.real_vars.insert(input.name.clone());
        }
        Self { fma, settings }
    }

    fn expr(&self, value: &Expr) -> String {
        let expr = |value: &Expr| self.expr(value);
        match value {
            Expr::Var(name) => candle::setting_property(name, "avgPeriod").map_or_else(
                || name.clone(),
                |property| format!("{}.{property}.averagePeriod", self.settings),
            ),
            Expr::IntLiteral(value) => value.to_string(),
            Expr::Literal(value) => format!("{value:?}"),
            Expr::ArrayAccess(array, index) => format!("{array}[{}]", expr(index)),
            Expr::BinOp(lhs, op, rhs) => {
                if fma::EMIT_FMA {
                    if let Some((a, b, c)) = fma::fuse_operands(lhs, op, rhs, &self.fma.view()) {
                        return format!("({}).addingProduct({}, {})", expr(c), expr(a), expr(b));
                    }
                }
                let spelling = match op {
                    BinOp::Add => "+",
                    BinOp::Sub => "-",
                    BinOp::Mul => "*",
                    BinOp::Div => "/",
                    BinOp::Mod => "%",
                    BinOp::LessEq => "<=",
                    BinOp::Less => "<",
                    BinOp::Greater => ">",
                    BinOp::GreaterEq => ">=",
                    BinOp::Eq => "==",
                    BinOp::NotEq => "!=",
                    BinOp::And => "&&",
                    BinOp::Or => "||",
                    other => panic!("unsupported candle operator: {other:?}"),
                };
                if matches!(op, BinOp::And | BinOp::Or) {
                    format!(
                        "({} {spelling} {})",
                        self.condition(lhs),
                        self.condition(rhs)
                    )
                } else {
                    let (mut left, mut right) = (expr(lhs), expr(rhs));
                    // C promotes the integer sign on a real-valued product.
                    if *op == BinOp::Mul {
                        if is_candle_color(lhs)
                            && !is_candle_color(rhs)
                            && !matches!(rhs.as_ref(), Expr::IntLiteral(_))
                        {
                            left = format!("Double({left})");
                        }
                        if is_candle_color(rhs)
                            && !is_candle_color(lhs)
                            && !matches!(lhs.as_ref(), Expr::IntLiteral(_))
                        {
                            right = format!("Double({right})");
                        }
                    }
                    format!("({left} {spelling} {right})")
                }
            }
            Expr::Not(value) => format!("!({})", self.condition(value)),
            Expr::Neg(value) => format!("-({})", expr(value)),
            Expr::Cast(VarType::Real, value) => format!("Double({})", expr(value)),
            Expr::Cast(VarType::Index | VarType::Integer, value) => format!("Int({})", expr(value)),
            Expr::Ternary(cond, yes, no) => {
                format!("({} ? {} : {})", self.condition(cond), expr(yes), expr(no))
            }
            Expr::FuncCall(name, args) => {
                if let Some(value) = candle::expression(name, args, expr, |property| {
                    format!("{}.{property}", self.settings)
                }) {
                    return value;
                }
                match (name.as_str(), args.as_slice()) {
                    ("min" | "max", [a, b]) => format!("Swift.{name}({}, {})", expr(a), expr(b)),
                    ("fabs", [value]) => format!("abs({})", expr(value)),
                    ("UNLIKELY", [cond]) => self.condition(cond),
                    _ => panic!("unsupported candle call: {name}({args:?})"),
                }
            }
            other => panic!("unsupported candle expression: {other:?}"),
        }
    }

    fn condition(&self, value: &Expr) -> String {
        match value {
            Expr::BinOp(
                _,
                BinOp::LessEq
                | BinOp::Less
                | BinOp::Greater
                | BinOp::GreaterEq
                | BinOp::Eq
                | BinOp::NotEq
                | BinOp::And
                | BinOp::Or,
                _,
            )
            | Expr::Not(_) => self.expr(value),
            Expr::FuncCall(name, args) if name == "UNLIKELY" => self.condition(&args[0]),
            _ => format!("({} != 0)", self.expr(value)),
        }
    }

    fn conditions(&self, value: &Expr, out: &mut Vec<String>) {
        if let Expr::BinOp(left, BinOp::And, right) = value {
            self.conditions(left, out);
            self.conditions(right, out);
        } else {
            out.push(self.condition(value));
        }
    }

    fn declaration(
        &self,
        source: &mut String,
        name: &str,
        ty: &VarType,
        init: Option<&Expr>,
        depth: usize,
    ) -> Result<(), String> {
        let indent = "    ".repeat(depth);
        let kind = match ty {
            VarType::Real => "Double",
            VarType::Index | VarType::Integer => "Int",
            VarType::RealArray(count) if init.is_none() => {
                writeln!(
                    source,
                    "{indent}var {name} = [Double](repeating: 0, count: {count})"
                )
                .unwrap();
                return Ok(());
            }
            other => return Err(format!("unsupported candle declaration type {other:?}")),
        };
        let init = init.map_or_else(String::new, |value| format!(" = {}", self.expr(value)));
        writeln!(source, "{indent}var {name}: {kind}{init}").unwrap();
        Ok(())
    }

    fn statement(
        &self,
        source: &mut String,
        statement: &Statement,
        depth: usize,
    ) -> Result<(), String> {
        let indent = "    ".repeat(depth);
        let expr = |value: &Expr| self.expr(value);
        let block = |source: &mut String, statements: &[Statement]| -> Result<(), String> {
            for statement in statements {
                self.statement(source, statement, depth + 1)?;
            }
            Ok(())
        };
        match statement {
            Statement::Comment(_) | Statement::UnrollHint { .. } => {}
            Statement::VarDecl {
                var_type,
                name,
                init,
            } => self.declaration(source, name, var_type, init.as_ref(), depth)?,
            Statement::Assign {
                target: Expr::PointerDeref(name),
                ..
            } if matches!(name.as_str(), "outBegIdx" | "outNBElement") => {}
            Statement::Assign {
                target: Expr::Var(name),
                ..
            } if name == "outIdx" => {}
            Statement::Assign {
                target: Expr::ArrayAccess(name, _),
                value,
                ..
            } if name == "outInteger" => {
                writeln!(source, "{indent}output = {}", expr(value)).unwrap();
            }
            Statement::Assign { target, value, .. } => {
                let value = fma::canonicalize_accumulator_add(target, value);
                writeln!(source, "{indent}{} = {}", expr(target), expr(&value)).unwrap();
            }
            Statement::If {
                condition,
                then_body,
                else_body,
                ..
            } => {
                let mut clauses = Vec::new();
                self.conditions(condition, &mut clauses);
                let condition = clauses.join(&format!(",\n{indent}   "));
                writeln!(source, "{indent}if {condition} {{").unwrap();
                block(source, then_body)?;
                if !else_body.is_empty() {
                    writeln!(source, "{indent}}} else {{").unwrap();
                    block(source, else_body)?;
                }
                writeln!(source, "{indent}}}").unwrap();
            }
            Statement::DoWhile { condition, body } => {
                writeln!(source, "{indent}repeat {{").unwrap();
                writeln!(source, "{indent}    var output: Int").unwrap();
                block(source, body)?;
                writeln!(source, "{indent}    emit(output)").unwrap();
                writeln!(source, "{indent}}} while {}", self.condition(condition)).unwrap();
            }
            Statement::While { condition, body } => {
                writeln!(source, "{indent}while {} {{", self.condition(condition)).unwrap();
                block(source, body)?;
                writeln!(source, "{indent}}}").unwrap();
            }
            Statement::ForC {
                init,
                condition,
                update,
                body,
            } => {
                self.statement(source, init, depth)?;
                writeln!(source, "{indent}while {} {{", self.condition(condition)).unwrap();
                block(source, body)?;
                self.statement(source, update, depth + 1)?;
                writeln!(source, "{indent}}}").unwrap();
            }
            Statement::Return {
                value: Some(Expr::Var(name)),
            } if name == "SUCCESS" => {}
            unsupported => return Err(format!("unsupported candle statement: {unsupported:?}")),
        }
        Ok(())
    }
}

fn is_candle_color(value: &Expr) -> bool {
    matches!(value, Expr::FuncCall(name, _) if name == "ta_candlecolor")
}
