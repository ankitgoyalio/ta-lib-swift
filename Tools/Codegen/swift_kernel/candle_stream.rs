//! Candle Loop plans keep derived ranges in bounded rings and raw OHLC lags
//! in scalar slots. The pinned analyzer rewrites both into a single-bar step.

use std::fmt::Write;
use ta_codegen_lib::ir::{Expr, Statement, VarType};
use ta_codegen_lib::streaming::{self, NameMap, StreamModel};

pub struct Names;

impl NameMap for Names {
    fn state(&self, name: &str) -> String {
        if name == "cur_outInteger" {
            "output".into()
        } else {
            format!("sp.{name}")
        }
    }

    fn bar(&self, array: &str) -> String {
        array.into()
    }

    fn output(&self, name: &str) -> Expr {
        assert_eq!(name, "outInteger");
        Expr::Var("output".into())
    }

    fn ring_buf(&self, var: &str, array: &str) -> String {
        format!("sp.ring_{var}_{array}")
    }

    fn ring_pos(&self, var: &str) -> String {
        format!("sp.ringPos_{var}")
    }

    fn ring_lag(&self, var: &str) -> String {
        format!("sp.ringLag_{var}")
    }

    fn ring_cap(&self, var: &str) -> String {
        format!("sp.ringCap_{var}")
    }

    fn win_buf(&self, _: &str, _: &str) -> String {
        unreachable!("candle rescan window")
    }
    fn win_pos(&self, _: &str) -> String {
        unreachable!("candle rescan window")
    }
    fn win_cap(&self, _: &str) -> String {
        unreachable!("candle rescan window")
    }
    fn circ_buf(&self, _: &str) -> String {
        unreachable!("candle circular window")
    }
    fn extrema_buf(&self, _: &str) -> String {
        unreachable!("candle extrema window")
    }
    fn extrema_mask(&self) -> String {
        unreachable!("candle extrema window")
    }
}

pub fn fields(model: &StreamModel<'_>) -> String {
    let mut source = String::new();
    for (name, ty) in &model.state {
        let initial = match ty {
            VarType::Real => ": Double = 0",
            VarType::Integer | VarType::Index => ": Int = 0",
            VarType::RealArray(count) => {
                writeln!(
                    source,
                    "    private var {name} = [Double](repeating: 0, count: {count})"
                )
                .unwrap();
                continue;
            }
            other => panic!("{}: unhandled candle state type {other:?}", model.func.name),
        };
        writeln!(source, "    private var {name}{initial}").unwrap();
    }
    for lag in &model.lags {
        for k in 1..=lag.depth {
            let field = StreamModel::lag_field(&lag.array, k);
            writeln!(source, "    private var {field}: Double = 0").unwrap();
        }
    }
    for ring in model.rings() {
        let var = &ring.var;
        writeln!(source, "    private var ringPos_{var} = 0").unwrap();
        writeln!(source, "    private var ringCap_{var} = 0").unwrap();
        if ring.back > 0 {
            writeln!(source, "    private var ringLag_{var} = 0").unwrap();
        }
        for array in &ring.arrays {
            writeln!(source, "    private var ring_{var}_{array}: [Double] = []").unwrap();
        }
    }
    source
}

/// Capture state after replaying an initial prefix of the Stream body. The
/// cursor and trailing indexes are already positioned for the next bar.
pub fn capture(model: &StreamModel<'_>, render: impl Fn(&Expr) -> String) -> String {
    let mut source = String::new();
    for (name, _) in &model.state {
        writeln!(source, "        sp.{name} = {name}").unwrap();
    }
    for lag in &model.lags {
        for k in 1..=lag.depth {
            let field = StreamModel::lag_field(&lag.array, k);
            writeln!(
                source,
                "        sp.{field} = {}[historyCount - {k}]",
                lag.array
            )
            .unwrap();
        }
    }
    for ring in model.rings() {
        let var = &ring.var;
        let cursor = &model.cursor;
        let cap = format!("sp.ringCap_{var}");
        let pos = format!("sp.ringPos_{var}");
        if ring.back == 0 {
            writeln!(source, "        {cap} = {cursor} - {var}").unwrap();
        } else {
            let lag = format!("sp.ringLag_{var}");
            writeln!(source, "        {lag} = {cursor} - {var}").unwrap();
            writeln!(source, "        {cap} = {lag} + {}", ring.back + 1).unwrap();
            writeln!(source, "        {pos} = historyCount % {cap}").unwrap();
        }
        for array in &ring.arrays {
            let buf = format!("sp.ring_{var}_{array}");
            let value = ring.derived.as_ref().map_or_else(
                || format!("{array}[bar]"),
                |derived| render(&streaming::derived_fill_value(derived, "bar")),
            );
            if ring.back == 0 {
                // Zero-lag transitions prewrite the current measurement into slot 0.
                // Match C's one-slot allocation while leaving logical capacity at zero.
                let empty = if ring.lag_ge1 {
                    String::new()
                } else {
                    format!("{cap} == 0 ? [0] : ")
                };
                writeln!(source, "        {buf} = {empty}((historyCount - {cap})..<historyCount).map {{ bar in {value} }}").unwrap();
            } else {
                writeln!(
                    source,
                    "        {buf} = [Double](repeating: 0, count: {cap})"
                )
                .unwrap();
                writeln!(
                    source,
                    "        for bar in (historyCount - {cap})..<historyCount {{"
                )
                .unwrap();
                writeln!(source, "            {buf}[bar % {cap}] = {value}").unwrap();
                writeln!(source, "        }}").unwrap();
            }
        }
    }
    source
}

pub struct Step {
    pub update: Vec<Statement>,
    pub peek: streaming::PeekTransition,
}

pub fn step(model: &StreamModel<'_>) -> Step {
    let names = Names;
    let update = streaming::build_transition(model, &names)
        .unwrap_or_else(|error| panic!("{}: {error}", model.func.name));
    let peek = streaming::peek_transition_widest(model, &names, &update, None)
        .unwrap_or_else(|error| panic!("{}: {error}", model.func.name));
    Step { update, peek }
}
