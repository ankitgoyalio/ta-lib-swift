use std::path::Path;
use ta_codegen_lib::ir::{Expr, LookbackExpr, ParamType, PriceComponent, Statement, VarType};
use ta_codegen_lib::parser::{c_source, yaml};
use ta_codegen_lib::streaming;

use super::{batch, expression, step};

pub fn emit(inputs: &Path, revision: &str) -> String {
    let path = inputs.join("cdldoji");
    let mut function = yaml::parse_yaml(&path.join("cdldoji.yaml"));
    c_source::wire_parsed_source(&mut function, &c_source::parse_c_source(&path.join("cdldoji.c")));

    let components = [PriceComponent::Open, PriceComponent::High, PriceComponent::Low, PriceComponent::Close];
    assert_eq!(function.inputs.len(), components.len());
    for (input, component) in function.inputs.iter().zip(components) {
        assert_eq!(input.name, component.input_name());
        assert!(matches!(input.param_type, ParamType::Real));
    }
    let [output] = function.outputs.as_slice() else { panic!("expected one CDLDOJI output") };
    assert!(matches!(output.param_type, ParamType::Integer));
    assert!(function.is_candlestick() && function.optional_inputs.is_empty() && function.display_shift.is_none());

    let Some(LookbackExpr::Code(lookback)) = function.lookback.as_ref() else {
        panic!("expected CDLDOJI lookback body");
    };
    let Some(Statement::Return { value: Some(Expr::Var(period)) }) = lookback.last() else {
        panic!("unsupported CDLDOJI lookback expression");
    };
    assert_eq!(period, "BodyDoji_avgPeriod");

    let model = streaming::analyze(&function).expect("analyze upstream CDLDOJI streaming");
    let [(state, VarType::Real)] = model.state.as_slice() else {
        panic!("expected a single CDLDOJI running total");
    };
    let [ring] = model.rings() else { panic!("expected a single CDLDOJI trailing ring") };
    assert!(ring.back == 0 && ring.fwd == 0 && !ring.lag_ge1);
    let derived = ring.derived.as_ref().expect("expected a derived candle range ring");
    assert_eq!(derived.raw_arrays, model.bar_inputs);
    assert!(model.temps.is_empty());

    let ring_history = expression(&derived.expr, &model, None);
    let Expr::FuncCall(name, arguments) = &derived.expr else {
        panic!("expected a candle range call in the derived ring");
    };
    let ring_incoming = candle_expression(name, arguments, |argument| match argument {
        Expr::ArrayAccess(input, index)
            if index.as_ref() == &Expr::Var(ring.var.clone()) && model.bar_inputs.contains(input) =>
            input.clone(),
        _ => panic!("unsupported derived candle range argument: {argument:?}"),
    });
    include_str!("CDLDOJI.swift.template")
        .replace("@REVISION@", revision)
        .replace("@IDENTIFIER@", &function.name)
        .replace("@GROUP@", &function.group)
        .replace("@NAME@", function.hint.as_deref().expect("function hint"))
        .replace("@OUTPUT@", &output.name)
        .replace("@STREAMING@", &function.streaming.to_string())
        .replace("@PERIOD@", period)
        .replace("@STATE@", state)
        .replace("@CURSOR@", &model.cursor)
        .replace("@TRAILING@", &ring.var)
        .replace("@BATCH@", batch(&function, &model, state).trim_end())
        .replace("@STEP@", step(&model, state, &ring.var).trim_end())
        .replace("@RING_HISTORY@", &ring_history)
        .replace("@RING_INCOMING@", &ring_incoming)
}

pub(super) fn candle_expression(name: &str, args: &[Expr], render: impl Fn(&Expr) -> String) -> String {
    match (name, args) {
        ("ta_realbody", [close, open]) => format!("abs({} - {})", render(close), render(open)),
        ("ta_candlerange", [Expr::Var(setting), prices @ ..])
            if setting == "BodyDoji_rangeType" && prices.len() == 4 =>
            format!("setting.measure({})", prices.iter().map(render).collect::<Vec<_>>().join(", ")),
        ("ta_candleaverage", [Expr::Var(range), Expr::Var(period), Expr::Var(factor), values @ ..])
            if range == "BodyDoji_rangeType" && period == "BodyDoji_avgPeriod"
                && factor == "BodyDoji_factor" && values.len() == 5 =>
            format!("setting.threshold({})", values.iter().map(render).collect::<Vec<_>>().join(", ")),
        _ => panic!("unsupported Swift call: {name}({args:?})"),
    }
}
