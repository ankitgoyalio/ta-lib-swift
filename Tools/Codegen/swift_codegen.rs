// An out-of-tree prototype backend for the pinned ta_codegen crate.
#[path = "swift_kernel/mod.rs"]
mod swift_kernel;
#[path = "swift_kernel/ema.rs"]
mod ema;
#[path = "swift_kernel/macd.rs"]
mod macd;

use std::path::Path;
use ta_codegen_lib::ir::{BinOp, Expr, LookbackExpr, ParamType, Statement, VarType};
use ta_codegen_lib::parser::{c_source, yaml};
use ta_codegen_lib::streaming;

fn main() {
    let mut args = std::env::args().skip(1);
    let inputs = args.next().expect("path to upstream ta_codegen/input");
    let revision = args.next().expect("upstream revision");
    match args.next().as_deref() {
        Some("SMA") => print!("{}", generate_sma(Path::new(&inputs), &revision)),
        Some("MACD") => print!("{}", macd::generate(Path::new(&inputs), &revision)),
        Some("EMA") => print!("{}", ema::generate(Path::new(&inputs), &revision)),
        Some("CDLDOJI") => print!("{}", swift_kernel::cdldoji::emit(Path::new(&inputs), &revision)),
        _ => panic!("expected supported function identifier"),
    }
}

fn generate_sma(inputs: &Path, revision: &str) -> String {
    let path = inputs.join("sma");

    let mut function = yaml::parse_yaml(&path.join("sma.yaml"));
    c_source::wire_parsed_source(&mut function, &c_source::parse_c_source(&path.join("sma.c")));

    let [input] = function.inputs.as_slice() else { panic!("expected one SMA input") };
    let [parameter] = function.optional_inputs.as_slice() else { panic!("expected one SMA parameter") };
    let [output] = function.outputs.as_slice() else { panic!("expected one SMA output") };
    assert!(matches!(input.param_type, ParamType::Real));
    assert!(matches!(output.param_type, ParamType::Real));
    assert!(matches!(parameter.param_type, ParamType::Integer));
    assert!(function.display_shift.is_none());

    let Some(LookbackExpr::Code(lookback)) = function.lookback.as_ref() else {
        panic!("expected SMA lookback body");
    };
    let Some(Statement::Return { value: Some(Expr::BinOp(period, BinOp::Sub, lag)) }) = lookback.last() else {
        panic!("unsupported SMA lookback expression");
    };
    assert_eq!(period.as_ref(), &Expr::Var(parameter.name.clone()));
    let Expr::IntLiteral(lag) = lag.as_ref() else { panic!("expected constant SMA lag") };
    let (min, max) = parameter.range.expect("period bounds");
    let default = parameter.default.expect("default period");
    assert!([min, max, default].iter().all(|value| value.fract() == 0.0));
    let model = streaming::analyze(&function).expect("analyze upstream SMA streaming");
    let [(state, VarType::Real)] = model.state.as_slice() else {
        panic!("expected a single SMA running total");
    };
    let [ring] = model.rings() else { panic!("expected a single SMA trailing ring") };
    assert_eq!(ring.arrays, [input.name.clone()]);
    assert!(ring.back == 0 && ring.fwd == 0 && ring.derived.is_none());

    let batch = swift_kernel::batch(&function, &model, state);
    let step = swift_kernel::step(&model, state, &ring.var);
    include_str!("swift_kernel/SMA.swift.template")
        .replace("@REVISION@", revision)
        .replace("@IDENTIFIER@", &function.name)
        .replace("@GROUP@", &function.group)
        .replace("@NAME@", function.hint.as_deref().expect("function hint"))
        .replace("@INPUT@", &input.name)
        .replace("@OUTPUT@", &output.name)
        .replace("@PARAMETER@", &parameter.name)
        .replace("@PARAMETER_NAME@", parameter.display_name.as_deref().expect("display name"))
        .replace("@DEFAULT@", &default.to_string())
        .replace("@MIN@", &min.to_string())
        .replace("@MAX@", &max.to_string())
        .replace("@LAG@", &lag.to_string())
        .replace("@STREAMING@", &function.streaming.to_string())
        .replace("@BATCH@", batch.trim_end())
        .replace("@STEP@", step.trim_end())
}
