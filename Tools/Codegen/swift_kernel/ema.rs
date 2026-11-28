use crate::swift_kernel::binary;
use std::path::Path;
use ta_codegen_lib::backends::builtins::unstable_level_counts;
use ta_codegen_lib::backends::fma::{
    build_fma_var_sets, canonicalize_accumulator_add, fuse_operands, GUARDED_INDEX_SEEDS,
};
use ta_codegen_lib::helper_registry::{try_inline_expr, HelperRegistry};
use ta_codegen_lib::ir::{BinOp, Expr, LookbackExpr, ParamType, Statement, VarType};
use ta_codegen_lib::parser::{c_source, yaml};
use ta_codegen_lib::streaming;

pub fn generate(inputs: &Path, revision: &str) -> String {
    let path = inputs.join("ema");
    let mut function = yaml::parse_yaml(&path.join("ema.yaml"));
    c_source::wire_parsed_source(
        &mut function,
        &c_source::parse_c_source(&path.join("ema.c")),
    );
    let ([input], [parameter], [output]) = (
        function.inputs.as_slice(),
        function.optional_inputs.as_slice(),
        function.outputs.as_slice(),
    ) else {
        panic!("expected a single EMA input, parameter, and output")
    };
    assert!(matches!(input.param_type, ParamType::Real));
    assert!(matches!(parameter.param_type, ParamType::Integer));
    assert!(matches!(output.param_type, ParamType::Real));
    assert!(function.display_shift.is_none());

    let model = streaming::analyze(&function).expect("analyze upstream EMA streaming");
    let [(beta, VarType::Real), (alpha, VarType::Real), (state, VarType::Real)] =
        model.state.as_slice()
    else {
        panic!("unsupported EMA stream state")
    };
    assert!(model.rings().is_empty() && model.lags.is_empty() && model.temps.is_empty());
    let identity = model.identity.as_ref().expect("EMA identity");
    assert_eq!(identity.pairs, [(output.name.clone(), input.name.clone())]);
    let Expr::BinOp(period, BinOp::Eq, identity_period) = &identity.condition else {
        panic!("unsupported EMA identity condition");
    };
    let Expr::IntLiteral(identity_period) = identity_period.as_ref() else {
        panic!("expected an integer EMA identity period");
    };
    assert_eq!(period.as_ref(), &Expr::Var(parameter.name.clone()));

    let Some(LookbackExpr::Code(lookback)) = &function.lookback else {
        panic!("expected EMA lookback body");
    };
    let [Statement::Return {
        value: Some(Expr::BinOp(base, BinOp::Add, stabilization)),
    }] = lookback.as_slice()
    else {
        panic!("unsupported EMA lookback")
    };
    let Expr::BinOp(lookback_period, BinOp::Sub, lag) = base.as_ref() else {
        panic!("unsupported EMA base lookback");
    };
    assert_eq!(lookback_period, period);
    let Expr::IntLiteral(lag) = lag.as_ref() else {
        panic!("expected constant EMA base lag")
    };
    assert_eq!(*lag, 1, "EMA seed must end on the base lookback");
    let Expr::FuncCall(name, args) = stabilization.as_ref() else {
        panic!("expected EMA stabilization call");
    };
    assert_eq!(name, "UNSTABLE_PERIOD");
    assert!(matches!(args.first(), Some(Expr::Var(id)) if id == "FUNC_UNST_EMA"));
    let counts = unstable_level_counts(args).expect("EMA automatic stabilization levels");
    let [precision4, precision8] = counts.as_slice() else {
        panic!("expected two automatic stabilization levels");
    };
    let helpers = HelperRegistry::from_dir(inputs);
    let expand_count = |count: &Expr| {
        let Expr::FuncCall(name, args) = count else {
            panic!("expected EMA count helper")
        };
        let helper = helpers.get(name).expect("EMA count helper definition");
        try_inline_expr(helper, args).expect("inline EMA count")
    };

    let batch = function
        .body
        .iter()
        .filter(|stmt| !matches!(stmt, Statement::Comment(_) | Statement::VarDecl { .. }))
        .collect::<Vec<_>>();
    let [_, beta_init, alpha_init, adjust_beta, _, _, _, _, seed_start, seed_count, seed_init, Statement::While {
        condition: seed_condition,
        body: seed_loop,
    }, seed_mean, Statement::While {
        condition: warmup_condition,
        body: warmup,
    }, _, _, _, _, _] = batch.as_slice()
    else {
        panic!("unsupported EMA batch body");
    };
    let get = |stmt, name: &str| assigned_value(stmt, name).expect("unsupported EMA assignment");
    let var = |name: &str| Box::new(Expr::Var(name.into()));
    assert_eq!(
        get(seed_start, &model.cursor),
        &Expr::BinOp(var("startIdx"), BinOp::Sub, var("lookbackTotal"))
    );
    let Expr::BinOp(counter, BinOp::Greater, zero) = seed_condition else {
        panic!("expected EMA countdown");
    };
    let Expr::PostDecrement(counter) = counter.as_ref() else {
        panic!("expected EMA seed counter")
    };
    let Expr::Var(counter) = counter.as_ref() else {
        panic!("expected named EMA seed counter")
    };
    assert_eq!(zero.as_ref(), &Expr::IntLiteral(0));
    assert_eq!(get(seed_count, counter), period.as_ref());
    assert_eq!(
        warmup_condition,
        &Expr::BinOp(var(&model.cursor), BinOp::LessEq, var("startIdx"))
    );
    let Statement::If {
        condition,
        then_body,
        else_body,
        ..
    } = adjust_beta
    else {
        panic!("expected EMA beta adjustment");
    };
    let [adjustment] = then_body.as_slice() else {
        panic!("unsupported EMA beta adjustment")
    };
    assert!(else_body.is_empty());

    let [step, Statement::Assign {
        target: Expr::ArrayAccess(out, _),
        value,
        ..
    }] = model.steady_stmts.as_slice()
    else {
        panic!("unsupported EMA stream transition")
    };
    assert_eq!(out, &output.name);
    assert_eq!(value, &Expr::Var(state.clone()));
    let [warmup_step] = warmup.as_slice() else {
        panic!("expected one EMA warm-up step")
    };
    assert_eq!(get(warmup_step, state), get(step, state));
    let recurrence = canonicalize_accumulator_add(&Expr::Var(state.clone()), get(step, state));
    let Expr::BinOp(left, op, right) = &recurrence else {
        panic!("expected EMA recurrence expression");
    };
    let types = build_fma_var_sets(&function.body, &function.outputs, &GUARDED_INDEX_SEEDS);
    let (a, b, c) = fuse_operands(left, op, right, &types.view()).expect("EMA fused recurrence");

    let render = |expr| expression(expr, &parameter.name, state, &input.name, &model.cursor);
    let coefficients = format!(
        "        var {beta} = {}\n        let {alpha} = {}\n        if {} {{ {beta} = {} }}",
        render(get(beta_init, beta)),
        render(get(alpha_init, alpha)),
        render(condition),
        render(get(adjustment, beta))
    );
    let [seed_step] = seed_loop.as_slice() else {
        panic!("expected one EMA seed accumulation")
    };
    let seed_total = match seed_init {
        Statement::Assign {
            target: Expr::Var(name),
            ..
        } => name,
        _ => panic!("unsupported EMA seed initialization"),
    };
    let Expr::BinOp(sum, BinOp::Div, divisor) = get(seed_mean, state) else {
        panic!("unsupported EMA seed mean");
    };
    assert_eq!(divisor.as_ref(), period.as_ref());
    let (min, max) = parameter.range.expect("period bounds");
    let default = parameter.default.expect("default period");
    assert!([min, max, default].iter().all(|value| value.fract() == 0.0));

    include_str!("EMA.swift.template")
        .replace("@REVISION@", revision)
        .replace("@IDENTIFIER@", &function.name)
        .replace("@GROUP@", &function.group)
        .replace("@NAME@", function.hint.as_deref().expect("function hint"))
        .replace("@INPUT@", &input.name)
        .replace("@OUTPUT@", &output.name)
        .replace("@PARAMETER@", &parameter.name)
        .replace(
            "@PARAMETER_NAME@",
            parameter.display_name.as_deref().expect("display name"),
        )
        .replace("@DEFAULT@", &default.to_string())
        .replace("@MIN@", &min.to_string())
        .replace("@MAX@", &max.to_string())
        .replace("@LAG@", &lag.to_string())
        .replace("@PRECISION4@", &render(&expand_count(precision4)))
        .replace("@PRECISION8@", &render(&expand_count(precision8)))
        .replace("@IDENTITY_PERIOD@", &identity_period.to_string())
        .replace("@STREAMING@", &function.streaming.to_string())
        .replace("@COEFFICIENTS@", &coefficients)
        .replace(
            "@RECURRENCE@",
            &format!("{}.addingProduct({}, {})", render(c), render(a), render(b)),
        )
        .replace("@SEED_TOTAL@", seed_total)
        .replace("@SEED_INITIAL@", &render(get(seed_init, seed_total)))
        .replace("@SEED_STEP@", &render(get(seed_step, seed_total)))
        .replace("@SEED@", &format!("{} / Double(period)", render(sum)))
}

fn assigned_value<'a>(stmt: &'a Statement, name: &str) -> Option<&'a Expr> {
    match stmt {
        Statement::Assign {
            target: Expr::Var(target),
            value,
            ..
        } if target == name => Some(value),
        _ => None,
    }
}

fn expression(expr: &Expr, period: &str, state: &str, input: &str, cursor: &str) -> String {
    let render = |expr| expression(expr, period, state, input, cursor);
    match expr {
        Expr::Var(name) if name == period => "period".into(),
        Expr::Var(name) if name == state => "value".into(),
        Expr::Var(name) => name.clone(),
        Expr::Literal(value) => format!("{value:?}"),
        Expr::IntLiteral(value) => value.to_string(),
        Expr::ArrayAccess(name, index)
            if name == input
                && matches!(index.as_ref(), Expr::PostIncrement(index)
                if matches!(index.as_ref(), Expr::Var(name) if name == cursor)) =>
        {
            input.into()
        }
        Expr::Ternary(condition, yes, no) => {
            format!("{} ? {} : {}", render(condition), render(yes), render(no))
        }
        Expr::Cast(VarType::Real, value) => format!("Double({})", render(value)),
        Expr::BinOp(left, op, right) => {
            format!("({} {} {})", render(left), binary(op), render(right))
        }
        unsupported => panic!("unsupported EMA expression: {unsupported:?}"),
    }
}
