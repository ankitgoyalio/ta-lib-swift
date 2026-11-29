use ta_codegen_lib::streaming::{PeriodBankArg, PeriodBankPlan};

pub fn emit(plan: &PeriodBankPlan<'_>) -> Result<&'static str, String> {
    // The plan's seed is the parent's first output minus each slot's
    // Lookback. Only the selected slot supplies the result for each bar.
    if plan.callee != "ma"
        || !matches!(plan.callee_opts.as_slice(), [PeriodBankArg::Period, PeriodBankArg::MAType])
        || plan.price_input != "inReal" || plan.period_input != "inPeriods"
        || plan.min_param != "optInMinPeriod" || plan.max_param != "optInMaxPeriod"
        || plan.matype_param != "optInMAType" || plan.output != "outReal"
    {
        return Err("unsupported period bank signature".into());
    }
    Ok(include_str!("swift_kernel/MAVP.swift.period_bank"))
}
