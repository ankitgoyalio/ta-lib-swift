//! Swift spellings for the candle helpers used by both batch and stream IR.

use ta_codegen_lib::ir::Expr;

/// Translate a pinned candle setting variable to its Swift property.
pub fn setting_property(name: &str, property: &str) -> Option<String> {
    let (setting, suffix) = name.rsplit_once('_')?;
    if suffix != property {
        return None;
    }
    match setting {
        "BodyLong" | "BodyVeryLong" | "BodyShort" | "BodyDoji" | "ShadowLong"
        | "ShadowVeryLong" | "ShadowShort" | "ShadowVeryShort" | "Near" | "Far" | "Equal" => Some(
            format!("{}{}", setting[..1].to_ascii_lowercase(), &setting[1..]),
        ),
        _ => None,
    }
}

pub fn expression(
    name: &str,
    args: &[Expr],
    render: impl Fn(&Expr) -> String,
    setting: impl Fn(&str) -> String,
) -> Option<String> {
    let call = |method: &str, range: &str, values: &[Expr]| {
        let property = setting_property(range, "rangeType").expect("candle range setting");
        let receiver = setting(&property);
        let arguments = values.iter().map(&render).collect::<Vec<_>>().join(", ");
        format!("{receiver}.{method}({arguments})")
    };
    Some(match (name, args) {
        ("ta_realbody", [close, open]) => format!("abs({} - {})", render(close), render(open)),
        ("ta_candlecolor", [close, open]) => {
            format!("({} >= {} ? 1 as Int : -1)", render(close), render(open))
        }
        ("ta_highlowrange", [high, low]) => format!("({} - {})", render(high), render(low)),
        ("ta_uppershadow", [high, close, open]) => {
            let (high, close, open) = (render(high), render(close), render(open));
            format!("({high} - ({close} >= {open} ? {close} : {open}))")
        }
        ("ta_lowershadow", [low, close, open]) => {
            let (low, close, open) = (render(low), render(close), render(open));
            format!("(({close} >= {open} ? {open} : {close}) - {low})")
        }
        ("ta_realbodygapup", [open, close, previous_open, previous_close]) => format!(
            "(Swift.min({}, {}) > Swift.max({}, {}) ? 1 as Int : 0)",
            render(open),
            render(close),
            render(previous_open),
            render(previous_close),
        ),
        ("ta_realbodygapdown", [open, close, previous_open, previous_close]) => format!(
            "(Swift.max({}, {}) < Swift.min({}, {}) ? 1 as Int : 0)",
            render(open),
            render(close),
            render(previous_open),
            render(previous_close),
        ),
        ("ta_candlegapup", [low, previous_high]) => format!(
            "({} > {} ? 1 as Int : 0)",
            render(low),
            render(previous_high)
        ),
        ("ta_candlegapdown", [high, previous_low]) => format!(
            "({} < {} ? 1 as Int : 0)",
            render(high),
            render(previous_low)
        ),
        ("ta_candlerange", [Expr::Var(range), prices @ ..]) if prices.len() == 4 => {
            call("measure", range, prices)
        }
        (
            "ta_candleaverage",
            [Expr::Var(range), Expr::Var(period), Expr::Var(factor), values @ ..],
        ) if values.len() == 5 => {
            let property = setting_property(range, "rangeType").expect("candle range setting");
            assert_eq!(
                setting_property(period, "avgPeriod").as_ref(),
                Some(&property)
            );
            assert_eq!(setting_property(factor, "factor").as_ref(), Some(&property));
            call("threshold", range, values)
        }
        _ => return None,
    })
}
