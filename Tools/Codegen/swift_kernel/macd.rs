use std::path::Path;
use ta_codegen_lib::backends::fma::{
    build_fma_var_sets, canonicalize_accumulator_add, fuse_operands, GUARDED_INDEX_SEEDS,
};
use ta_codegen_lib::ir::{BinOp, Expr, LookbackExpr, ParamType, Statement, StreamTier, VarType};
use ta_codegen_lib::parser::{c_source, yaml};
use ta_codegen_lib::streaming::{self, StreamModel};

pub fn generate(inputs: &Path, revision: &str) -> String {
    let path = inputs.join("macd");
    let mut function = yaml::parse_yaml(&path.join("macd.yaml"));
    c_source::wire_parsed_source(
        &mut function,
        &c_source::parse_c_source(&path.join("macd.c")),
    );
    let ([input], [fast, slow, signal], [line, signal_line, histogram]) = (
        function.inputs.as_slice(),
        function.optional_inputs.as_slice(),
        function.outputs.as_slice(),
    ) else {
        panic!("expected MACD's single input, three periods and three outputs");
    };
    assert!(matches!(input.param_type, ParamType::Real));
    assert!(function
        .outputs
        .iter()
        .all(|output| matches!(output.param_type, ParamType::Real)));
    assert!(function.display_shift.is_none());

    let model = streaming::analyze(&function).expect("analyze upstream MACD streaming");
    assert_eq!(model.tier, StreamTier::T2);
    assert!(model.rings().is_empty() && model.lags.is_empty());
    let scalars = [
        "prevFast", "prevSlow", "prevSignal", "slowK", "fastK", "signalK", "slowBeta", "fastBeta",
        "signalBeta",
    ];
    assert_eq!(model.state, scalars.map(|name| (name.into(), VarType::Real)));
    assert_eq!(
        model.outputs,
        [line.name.clone(), signal_line.name.clone(), histogram.name.clone()]
    );
    check_transition(&model, &signal.name);

    let Some(LookbackExpr::Code(lookback)) = &function.lookback else {
        panic!("expected MACD lookback body");
    };
    let Some(Statement::Return {
        value: Some(Expr::BinOp(slow_leg, BinOp::Add, signal_leg)),
    }) = lookback.last()
    else {
        panic!("expected MACD's additive EMA lookback");
    };
    for (leg, parameter) in [(slow_leg, slow), (signal_leg, signal)] {
        assert_eq!(
            leg.as_ref(),
            &Expr::FuncCall("ema_lookback".into(), vec![Expr::Var(parameter.name.clone())])
        );
    }

    let mut source = include_str!("MACD.swift.template")
        .replace("@REVISION@", revision)
        .replace("@IDENTIFIER@", &function.name)
        .replace("@GROUP@", &function.group)
        .replace("@NAME@", function.hint.as_deref().expect("function hint"))
        .replace("@INPUT@", &input.name)
        .replace("@LINE@", &line.name)
        .replace("@SIGNAL_LINE@", &signal_line.name)
        .replace("@HISTOGRAM@", &histogram.name)
        .replace("@STREAMING@", &function.streaming.to_string());
    for (label, parameter) in [("FAST", fast), ("SLOW", slow), ("SIGNAL", signal)] {
        assert!(matches!(parameter.param_type, ParamType::Integer));
        let (min, max) = parameter.range.expect("period bounds");
        let default = parameter.default.expect("default period");
        assert!([min, max, default].iter().all(|value| value.fract() == 0.0));
        // MACD's private period-zero coefficients are unreachable on this public surface.
        assert!(min >= if label == "SIGNAL" { 1.0 } else { 2.0 });
        for (field, value) in [
            ("PARAMETER", parameter.name.clone()),
            ("NAME", parameter.display_name.clone().expect("display name")),
            ("DEFAULT", default.to_string()),
            ("MIN", min.to_string()),
            ("MAX", max.to_string()),
        ] {
            source = source.replace(&format!("@{label}_{field}@"), &value);
        }
    }
    source
}

// These are the EMA transitions that the Swift wrapper shares with generated EMA.
// Check the upstream stream IR and fusion order before using that lowering.
fn check_transition(model: &StreamModel<'_>, signal_period: &str) {
    let [read, fast, slow, difference, signal_branch, line_output, signal_output, histogram_output, increment] =
        model.steady_stmts.as_slice()
    else {
        panic!("unsupported MACD stream transition");
    };
    let var = |name: &str| Expr::Var(name.into());
    let binary = |lhs: Expr, op, rhs: Expr| Expr::BinOp(Box::new(lhs), op, Box::new(rhs));
    let input = Expr::ArrayAccess(
        model.bar_inputs[0].clone(),
        Box::new(Expr::PostIncrement(Box::new(var(&model.cursor)))),
    );
    assert_eq!(assigned_value(read, &var("tempReal")), &input);
    assert_eq!(
        assigned_value(difference, &var("macdValue")),
        &binary(var("prevFast"), BinOp::Sub, var("prevSlow"))
    );

    let Statement::If {
        condition,
        then_body,
        else_body,
        ..
    } = signal_branch
    else {
        panic!("expected MACD's signal-period-one branch");
    };
    assert_eq!(
        condition,
        &binary(var(signal_period), BinOp::Eq, Expr::IntLiteral(1))
    );
    let ([identity], [signal]) = (then_body.as_slice(), else_body.as_slice()) else {
        panic!("unsupported MACD signal transition");
    };
    assert_eq!(assigned_value(identity, &var("prevSignal")), &var("macdValue"));

    let types = build_fma_var_sets(model.body, &model.func.outputs, &GUARDED_INDEX_SEEDS);
    for (statement, state, alpha, beta, sample) in [
        (fast, "prevFast", "fastK", "fastBeta", "tempReal"),
        (slow, "prevSlow", "slowK", "slowBeta", "tempReal"),
        (signal, "prevSignal", "signalK", "signalBeta", "macdValue"),
    ] {
        let state = var(state);
        let recurrence = canonicalize_accumulator_add(&state, assigned_value(statement, &state));
        let Expr::BinOp(left, op, right) = &recurrence else {
            panic!("expected MACD recurrence expression");
        };
        let (a, b, c) = fuse_operands(left, op, right, &types.view()).expect("MACD fused recurrence");
        assert_eq!(a, &var(beta));
        assert_eq!(b, &state);
        assert_eq!(c, &binary(var(alpha), BinOp::Mul, var(sample)));
    }

    let out_index = var("outIdx");
    assert!(model.out_index_vars.contains("outIdx"));
    let writes = [line_output, signal_output, histogram_output];
    let values = [
        var("macdValue"),
        var("prevSignal"),
        binary(var("macdValue"), BinOp::Sub, var("prevSignal")),
    ];
    for ((statement, name), value) in writes.into_iter().zip(&model.outputs).zip(values) {
        let target = Expr::ArrayAccess(name.clone(), Box::new(out_index.clone()));
        assert_eq!(assigned_value(statement, &target), &value);
    }
    assert_eq!(
        assigned_value(increment, &out_index),
        &binary(out_index.clone(), BinOp::Add, Expr::IntLiteral(1))
    );
}

fn assigned_value<'a>(statement: &'a Statement, expected_target: &Expr) -> &'a Expr {
    let Statement::Assign { target, value, .. } = statement else {
        panic!("expected MACD assignment");
    };
    assert_eq!(target, expected_target);
    value
}
