import TALib

let result = try CalculationContext.default.sma([1, 2, 3, 4], period: 3)
precondition(result.outputOffset == 2 && result.values == [2, 3])
