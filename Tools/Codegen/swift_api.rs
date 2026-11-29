use std::fmt::Write;
use ta_codegen_lib::backends::abstract_rows::{FuncRow, InputKind, OptDomain, OutputKind};
use ta_codegen_lib::ir::{FuncDef, LookbackExpr};

pub struct Series {
    pub name: String,
    pub label: String,
    pub kind: &'static str,
    pub ty: &'static str,
}

impl Series {
    fn new(name: &str, label: String, integer: bool) -> Self {
        let (kind, ty) = if integer { ("integer", "Int") } else { ("real", "Double") };
        Self { name: name.into(), label, kind, ty }
    }
}

pub struct OptionParameter {
    pub name: String,
    pub label: String,
    pub display_name: String,
    pub kind: &'static str,
    pub ty: &'static str,
    pub default: String,
    pub bounds: String,
    pub default_case: Option<String>,
}

pub struct Signature {
    pub inputs: Vec<Series>,
    pub outputs: Vec<Series>,
    pub options: Vec<OptionParameter>,
}

pub fn lower_first(name: &str) -> String {
    let mut chars = name.chars();
    chars.next().map_or_else(String::new, |first| first.to_ascii_lowercase().to_string() + chars.as_str())
}

impl OptionParameter {
    fn typed_default(&self) -> &str {
        self.default_case.as_deref().unwrap_or(&self.default)
    }
}

impl Signature {
    pub fn new(row: &FuncRow) -> Result<Self, String> {
        let mut inputs = Vec::new();
        for input in &row.inputs {
            match input.kind {
                InputKind::Price => inputs.extend(input.signature_components.iter().map(|component|
                    Series::new(component.input_name(), component.token().into(), false))),
                _ => {
                    let label = if input.param_name == "inPeriods" { "periods" } else { "_" };
                    inputs.push(Series::new(&input.param_name, label.into(), input.kind == InputKind::Integer));
                },
            }
        }
        let outputs = row.outputs.iter().map(|output| {
            let name = output.param_name.strip_prefix("out").unwrap_or(&output.param_name);
            let name = name.strip_prefix(&row.name).filter(|name| !name.is_empty()).unwrap_or(name);
            let label = match (row.name.as_str(), name) {
                ("MACD" | "MACDEXT" | "MACDFIX", "MACD") => "line".into(),
                ("MACDEXT" | "MACDFIX", "MACDSignal") | ("MACD", "Signal") | ("KSTEXT", "KSTSignal") => "signal".into(),
                ("MACDEXT" | "MACDFIX", "MACDHist") | ("MACD", "Hist") => "histogram".into(),
                _ if name.bytes().all(|byte| byte.is_ascii_uppercase() || byte.is_ascii_digit()) => name.to_lowercase(),
                _ => lower_first(name),
            };
            Series::new(&output.param_name, label, output.kind == OutputKind::Integer)
        }).collect();
        let mut options = Vec::new();
        for option in &row.opt_inputs {
            let (kind, ty, default, bounds, default_case) = match &option.domain {
                OptDomain::IntegerRange { min, max, default, .. } =>
                    ("integer", "Int", default.to_string(), format!("integer({min}...{max})"), None),
                OptDomain::RealRange { min, max, default, .. } =>
                    ("real", "Double", format!("{default:?}"), format!("real({min:?}...{max:?})"), None),
                OptDomain::IntegerList { values, default } if option.param_name.ends_with("MAType") => {
                    let default_name = &values.iter().find(|(value, _)| value == default)
                        .ok_or("missing default MA type")?.1;
                    let choices = joined(values.iter().map(|(value, name)|
                        format!("IntegerParameterChoice(value: {value}, name: {name:?})")));
                    ("integer", "MovingAverageType", default.to_string(),
                        format!("integerList([{choices}])"), Some(format!(".{}", default_name.to_lowercase())))
                },
                _ => return Err(format!("unsupported parameter domain for {}", option.param_name)),
            };
            let suffix = option.param_name.strip_prefix("optIn").unwrap_or(&option.param_name);
            let label = match suffix {
                "TimePeriod" => "period".into(),
                "ATRPeriod" => "atrPeriod".into(),
                "BBPeriod" => "bbPeriod".into(),
                "CMOPeriod" => "cmoPeriod".into(),
                "EMAPeriod" => "emaPeriod".into(),
                "KCPeriod" => "kcPeriod".into(),
                "MAType" => "maType".into(),
                "ROCPeriod" => "rocPeriod".into(),
                "FastK_Period" | "FastD_Period" | "FastD_MAType" |
                "SlowK_Period" | "SlowK_MAType" | "SlowD_Period" | "SlowD_MAType" =>
                    lower_first(&suffix.replace('_', "")),
                _ => lower_first(suffix),
            };
            options.push(OptionParameter {
                name: option.param_name.clone(), label, display_name: option.display_name.clone(),
                kind, ty, default, bounds, default_case,
            });
        }
        Ok(Self { inputs, outputs, options })
    }

    pub fn value_type(&self, name: &str, batch: bool) -> String {
        match (self.outputs.as_slice(), batch) {
            ([output], true) => format!("[{}]", output.ty),
            ([output], false) => output.ty.into(),
            (_, true) => format!("{name}BatchValues"),
            (_, false) => format!("{name}Value"),
        }
    }
}

pub fn joined(parts: impl IntoIterator<Item = String>) -> String {
    parts.into_iter().collect::<Vec<_>>().join(", ")
}

fn list(parts: impl IntoIterator<Item = String>) -> String {
    let parts = joined(parts);
    if parts.is_empty() { String::new() } else { format!("{parts}, ") }
}

pub fn emit(function: &FuncDef, row: &FuncRow, helpers: &ta_codegen_lib::helper_registry::HelperRegistry) -> Result<String, String> {
    let sig = Signature::new(row)?;
    let name = &row.name;
    let method = name.to_lowercase();
    let swift_method = identifier(&method);
    let value = sig.value_type(name, false);
    let batch = sig.value_type(name, true);
    let kernel = format!("{name}Kernel");
    let stream = format!("{name}Stream");
    let mut source = String::new();

    if sig.outputs.len() > 1 {
        for (ty, is_batch) in [(&value, false), (&batch, true)] {
            writeln!(source, "public struct {ty}: Equatable, Sendable {{").unwrap();
            for output in &sig.outputs {
                let field_type = if is_batch { format!("[{}]", output.ty) } else { output.ty.into() };
                writeln!(source, "    public let {}: {field_type}", output.label).unwrap();
            }
            source.push_str("}\n\n");
        }
    }

    let options = joined(sig.options.iter().map(|p|
        format!("{} {}: {} = {}", p.label, p.name, p.ty, p.typed_default())));
    let public_options = list(sig.options.iter().map(|p|
        format!("{} {}: {} = {}", p.label, p.name, p.ty, p.typed_default())));
    let options_call = joined(sig.options.iter().map(|p| format!("{}: {}", p.label, p.name)));
    let kernel_options = list(sig.options.iter().map(|p| format!("{}: {}", p.name, p.name)));
    let signature_inputs = |history: bool| list(sig.inputs.iter().map(|input| {
        let label = if history && input.label == "_" && (sig.inputs.len() == 1 || name == "MAVP") {
            "history"
        } else { &input.label };
        format!("{label} {}: [{}]", input.name, input.ty)
    }));
    let scalar_inputs = joined(sig.inputs.iter().map(|input| format!(
        "{} {}: {}", input.label, input.name, input.ty)));
    let history_call = list(sig.inputs.iter().map(|input| {
        let label = if input.label == "_" && (sig.inputs.len() == 1 || name == "MAVP") { "history" } else { &input.label };
        argument(label, &input.name)
    }));
    let kernel_batch_inputs = list(sig.inputs.iter().map(|i| format!("{}: {}", i.name, i.name)));
    let kernel_bar_inputs = list(sig.inputs.iter().map(|i| format!("{}: {}[index]", i.name, i.name)));
    let kernel_scalar_inputs = list(sig.inputs.iter().map(|i| format!("{}: {}", i.name, i.name)));
    let call_options = list(sig.options.iter().map(|p| format!("{}: {}", p.label, p.name)));
    let throws = if options.is_empty() { "" } else { " throws" };
    let check = if options.is_empty() { "" } else { "try " };
    let lookback = match function.lookback.as_ref() {
        _ if name == "MA" => "        MAKernel.lookback(context: self, optInTimePeriod: optInTimePeriod, optInMAType: optInMAType)\n".into(),
        Some(LookbackExpr::Code(body)) => {
            let mut source = sig.options.iter()
                .filter(|p| crate::swift_lookback::writes(body, &p.name) > 0)
                .map(|p| format!("        var {} = {}\n", p.name, p.name))
                .collect::<String>();
            source.push_str(&crate::swift_lookback::body(body, "        ", helpers)?);
            source
        },
        _ => return Err("unsupported Lookback declaration".into()),
    };

    let mut validation = String::new();
    for p in &sig.options {
        if p.default_case.is_none() {
            let bounds = p.bounds.strip_prefix(p.kind).unwrap().trim_start_matches('(').trim_end_matches(')');
            writeln!(validation, "        _ = try Validation.{}({}, named: {:?}, in: {})", p.kind, p.name, p.name, bounds).unwrap();
        }
    }
    let resolved_lookback = format!("resolved{name}Lookback");
    if name == "MAVP" {
        validation.push_str("        guard optInMinPeriod <= optInMaxPeriod else {\n            throw CalculationError.invalidParameter(name: \"optInMinPeriod\")\n        }\n");
    }
    if name == "FRAMA" {
        validation.push_str("        guard optInTimePeriod.isMultiple(of: 2) else {\n            throw CalculationError.invalidParameter(name: \"optInTimePeriod\")\n        }\n");
    }
    if name == "SQZMOM" {
        validation.push_str("        guard optInFactorNormal <= optInFactorWide else {\n            throw CalculationError.invalidParameter(name: \"optInFactorNormal\")\n        }\n        guard optInFactorNarrow <= optInFactorNormal else {\n            throw CalculationError.invalidParameter(name: \"optInFactorNarrow\")\n        }\n");
    }
    let resolved_options: String = sig.options.iter().filter_map(|p| p.default_case.as_ref().map(|fallback|
        format!("        let {0} = {0}.resolvingDefault(as: {fallback})\n", p.name)
    )).collect();
    let positional = joined(sig.options.iter().map(|p| p.name.clone()));
    let resolved_parameters = joined(sig.options.iter().map(|p| format!("_ {}: {}", p.name, p.ty)));
    writeln!(source, "extension CalculationContext {{\n    public func {method}Lookback({options}){throws} -> Int {{").unwrap();
    let wrapper_lookback = if resolved_options.is_empty() {
        write!(source, "{validation}        return {resolved_lookback}({positional})\n    }}\n\n").unwrap();
        format!("{check}{method}Lookback({options_call})")
    } else {
        let validated = format!("validated{name}Lookback");
        writeln!(source, "{resolved_options}        return try {validated}({positional})\n    }}\n").unwrap();
        writeln!(source, "    private func {validated}({resolved_parameters}) throws -> Int {{\n{validation}        return {resolved_lookback}({positional})\n    }}\n").unwrap();
        format!("try {validated}({positional})")
    };
    writeln!(source, "    func {resolved_lookback}({resolved_parameters}) -> Int {{\n{lookback}    }}\n").unwrap();
    let shift_options = if function.has_display_shift() {
        let separator = if options.is_empty() { "" } else { ", " };
        format!("outputIndex outputIdx: Int = 0{separator}{options}")
    } else { options.clone() };
    let shift_throws = if function.has_display_shift() { " throws" } else { throws };
    writeln!(source, "    public func {method}DisplayShift({shift_options}){shift_throws} -> Int {{").unwrap();
    if !options.is_empty() {
        writeln!(source, "        _ = try {method}Lookback({options_call})").unwrap();
    }
    if let Some(body) = &function.display_shift {
        writeln!(source, "        guard (0..<{}).contains(outputIdx) else {{\n            throw CalculationError.invalidOutput(name: String(outputIdx))\n        }}", sig.outputs.len()).unwrap();
        source.push_str(&crate::swift_lookback::body(body, "        ", helpers)?);
    } else {
        source.push_str("        return 0\n");
    }
    source.push_str("    }\n\n");

    let empty = if sig.outputs.len() == 1 { "[]".into() } else {
        format!("{batch}({})", joined(sig.outputs.iter().map(|o| format!("{}: []", o.label))))
    };
    let primary = &sig.inputs[0].name;
    let other_counts = joined(sig.inputs.iter().skip(1).map(|i| format!("({:?}, {}.count)", i.name, i.name)));
    let range_check = |range: &str| format!("try Validation.batchRange({range}, inputCount: {primary}.count, otherInputs: [{other_counts}])");
    let finite_checks = sig.inputs.iter().filter(|i| i.kind == "real")
        .map(|i| format!("        try Validation.finite({}, series: {:?})\n", i.name, i.name)).collect::<String>();
    writeln!(source, "    public func {swift_method}(\n        {}{public_options}range: ClosedRange<Int>? = nil\n    ) throws -> BatchResult<{batch}> {{", signature_inputs(false)).unwrap();
    writeln!(source, "{resolved_options}        let lookback = {wrapper_lookback}\n        let range = {}", range_check("range")).unwrap();
    source.push_str(&finite_checks);
    // These child calculations may start before the aligned public range.
    let requested_start = if matches!(name.as_str(), "BBANDS" | "BBW" | "PERCENTB" | "APO") {
        "requestedStart: range.lowerBound, "
    } else {
        ""
    };
    let kernel_range = if matches!(name.as_str(), "PPO" | "PVO") { "range" } else { "start...range.upperBound" };
    writeln!(source, "        guard let range, range.upperBound >= lookback else {{\n            return BatchResult(outputOffset: nil, values: {empty})\n        }}\n        let start = Swift.max(lookback, range.lowerBound)\n        let values = {kernel}.batch(context: self, {kernel_batch_inputs}{kernel_options}{requested_start}range: {kernel_range})\n        return BatchResult(outputOffset: start, values: values)\n    }}\n").unwrap();

    let history_signature = format!("{}{public_options}", signature_inputs(true));
    let history_signature = history_signature.trim_end_matches(", ");
    let history_args = format!("{history_call}{call_options}");
    writeln!(source, "    public func open{name}({history_signature}) throws -> {stream} {{\n        try seed{name}({history_args}emit: {{ _ in }})\n    }}\n").unwrap();
    writeln!(source, "    public func open{name}AndFill(\n        {history_signature}\n    ) throws -> (stream: {stream}, result: BatchResult<{batch}>) {{\n        var values: [{value}] = []\n        let stream = try seed{name}({history_args}emit: {{ values.append($0) }})").unwrap();
    let filled = if sig.outputs.len() == 1 { "values".into() } else {
        format!("{batch}({})", joined(sig.outputs.iter().map(|o| format!("{}: values.map(\\.{})", o.label, o.label))))
    };
    writeln!(source, "        return (stream, BatchResult(outputOffset: stream.outputRange.lowerBound, values: {filled}))\n    }}\n").unwrap();
    writeln!(source, "    private func seed{name}(\n        {}{public_options}emit: ({value}) -> Void\n    ) throws -> {stream} {{", signature_inputs(true)).unwrap();
    writeln!(source, "{resolved_options}        let lookback = {wrapper_lookback}\n        _ = {}", range_check("nil")).unwrap();
    source.push_str(&finite_checks);
    writeln!(source, "        try Validation.history(count: {primary}.count, lookback: lookback)").unwrap();
    let update_result = if function.is_candlestick() {
        writeln!(source, "        var last: {value}?\n        let kernel = {kernel}.open(context: self, {kernel_batch_inputs}{kernel_options}range: lookback...({primary}.count - 1)) {{ value in\n            last = value\n            emit(value)\n        }}").unwrap();
        ""
    } else {
        let initial_options = if kernel_options.is_empty() { String::new() } else { format!(", {}", kernel_options.trim_end_matches(", ")) };
        writeln!(source, "        var kernel = {kernel}(context: self{initial_options})\n        var last: {value}?\n        for index in {primary}.indices {{\n            let value = kernel.update({kernel_bar_inputs}index: index)\n            if index >= lookback, let value {{\n                last = value\n                emit(value)\n            }}\n        }}").unwrap();
        "!"
    };
    writeln!(source, "        return {stream}(kernel: kernel, lookback: lookback, nextIndex: {primary}.count, value: last!)\n    }}\n}}\n").unwrap();

    writeln!(source, "public struct {stream}: Sendable {{\n    private var kernel: {kernel}\n    private let lookback: Int\n    private var nextIndex: Int\n    public private(set) var value: {value}\n\n    fileprivate init(kernel: {kernel}, lookback: Int, nextIndex: Int, value: {value}) {{\n        self.kernel = kernel\n        self.lookback = lookback\n        self.nextIndex = nextIndex\n        self.value = value\n    }}\n\n    public var outputRange: ClosedRange<Int> {{ lookback...(nextIndex - 1) }}").unwrap();
    let scalar_validation = format!("        guard nextIndex <= Validation.maxIndex else {{ throw CalculationError.invalidEndIndex(nextIndex) }}\n{}",
        sig.inputs.iter().filter(|i| i.kind == "real").map(|i| format!("        try Validation.finite({}, series: {:?}, index: nextIndex)\n", i.name, i.name)).collect::<String>());
    writeln!(source, "\n    public func peek({scalar_inputs}) throws -> {value} {{\n{scalar_validation}        return kernel.peek({kernel_scalar_inputs}index: nextIndex)\n    }}").unwrap();
    writeln!(source, "\n    @discardableResult\n    public mutating func update({scalar_inputs}) throws -> {value} {{\n{scalar_validation}        value = kernel.update({kernel_scalar_inputs}index: nextIndex){update_result}\n        nextIndex += 1\n        return value\n    }}\n}}\n").unwrap();

    source.push_str(&definition(function, row)?);
    Ok(source)
}

pub fn definition(function: &FuncDef, row: &FuncRow) -> Result<String, String> {
    let sig = Signature::new(row)?;
    let name = &row.name;
    let method = name.to_lowercase();
    let swift_method = identifier(&method);
    let mut source = String::new();
    let batch_input_call = list(sig.inputs.iter().map(|i| argument(&i.label, &i.name)));
    let call_options = list(sig.options.iter().map(|p| format!("{}: {}", p.label, p.name)));
    let options_call = joined(sig.options.iter().map(|p| format!("{}: {}", p.label, p.name)));

    writeln!(source, "extension FunctionDefinition {{\n    static let {swift_method} = FunctionDefinition(\n        metadata: FunctionMetadata(\n            identifier: {name:?}, group: {:?}, name: {:?},", function.group, row.hint).unwrap();
    for (label, fields) in [("inputs", &sig.inputs), ("outputs", &sig.outputs)] {
        writeln!(source, "            {label}: [").unwrap();
        for (index, field) in fields.iter().enumerate() {
            let display_shift = if label == "outputs" &&
                function.outputs[index].flags.iter().any(|flag| flag == "display_shift") {
                ", supportsDisplayShift: true"
            } else { "" };
            writeln!(source, "                SeriesMetadata(name: {:?}, kind: .{}{display_shift}),", field.name, field.kind).unwrap();
        }
        writeln!(source, "            ],").unwrap();
        if label == "inputs" {
            if sig.options.is_empty() {
                writeln!(source, "            parameters: [],").unwrap();
            } else {
                writeln!(source, "            parameters: [").unwrap();
                for p in &sig.options {
                    writeln!(source, "                ParameterMetadata(name: {:?}, displayName: {:?}, defaultValue: .{}({}), bounds: .{}),",
                        p.name, p.display_name, p.kind, p.default, p.bounds).unwrap();
                }
                writeln!(source, "            ],").unwrap();
            }
        }
    }
    let parameter_arg = if sig.options.is_empty() { "_" } else { "parameters" };
    let check = if sig.options.is_empty() { "" } else { "try " };
    let shift_call = if function.has_display_shift() {
        format!("outputIndex: outputIndex{}", if options_call.is_empty() {
            String::new()
        } else { format!(", {options_call}") })
    } else { options_call.clone() };
    let shift_check = if function.has_display_shift() { "try " } else { check };
    let output_index = if function.has_display_shift() { "let outputIndex" } else { "outputIndex != nil" };
    let parameters = parameter_decoding(&sig, "            ");
    writeln!(source, "            supportsStreaming: {}\n        ),\n        query: {{ context, {parameter_arg}, outputIndex in", function.streaming).unwrap();
    source.push_str(&parameters);
    writeln!(source, "            if {output_index} {{\n                return {shift_check}context.{method}DisplayShift({shift_call})\n            }}\n            return {check}context.{method}Lookback({options_call})\n        }}\n    ) {{ context, inputs, {parameter_arg}, range in").unwrap();
    for i in &sig.inputs {
        writeln!(source, "        guard case let .{}({}) = inputs[{:?}] else {{\n            throw CalculationError.invalidInput(name: {:?})\n        }}", i.kind, i.name, i.name, i.name).unwrap();
    }
    source.push_str(&parameter_decoding(&sig, "        "));
    let outputs = joined(sig.outputs.iter().map(|o| {
        let accessor = if sig.outputs.len() == 1 { String::new() } else { format!(".{}", o.label) };
        format!("{:?}: .{}(result.values{accessor})", o.name, o.kind)
    }));
    writeln!(source, "        let result = try context.{swift_method}({batch_input_call}{call_options}range: range)\n        return BatchResult(outputOffset: result.outputOffset, values: [{outputs}])\n    }}\n}}\n").unwrap();
    Ok(source)
}

fn parameter_decoding(sig: &Signature, indent: &str) -> String {
    let mut source = String::new();
    for p in &sig.options {
        let field = if p.default_case.is_some() { format!("{}Raw", p.name) } else { p.name.clone() };
        writeln!(source, "{indent}guard case let .{}({}) = parameters[{:?}] ?? .{}({}) else {{\n{indent}    throw CalculationError.invalidParameter(name: {:?})\n{indent}}}", p.kind, field, p.name, p.kind, p.default, p.name).unwrap();
        if p.default_case.is_some() {
            writeln!(source, "{indent}guard let {} = MovingAverageType(rawValue: {field}) else {{\n{indent}    throw CalculationError.invalidParameter(name: {:?})\n{indent}}}", p.name, p.name).unwrap();
        }
    }
    source
}

pub fn argument(label: &str, value: &str) -> String {
    if label == "_" { value.into() } else { format!("{label}: {value}") }
}

pub fn identifier(name: &str) -> String {
    match name {
        "var" | "default" => format!("`{name}`"),
        _ => name.into(),
    }
}
