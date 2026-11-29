import Darwin

/// The SWAK two-pole rows share a recurrence and differ in their coefficients,
/// input numerator, and steady-state starting output.
struct TwoPoleFilter: Sendable {
    private let inputGain: Double
    private let firstFeedback: Double
    private let secondFeedback: Double
    private let passesConstant: Bool
    private var previousInput = 0.0
    private var olderInput = 0.0
    private var previousOutput = 0.0
    private var olderOutput = 0.0

    init(inputGain: Double, firstFeedback: Double, secondFeedback: Double, passesConstant: Bool) {
        self.inputGain = inputGain
        self.firstFeedback = firstFeedback
        self.secondFeedback = secondFeedback
        self.passesConstant = passesConstant
    }

    /// The repeated real pole used by the SWAK Gaussian, Butterworth, and
    /// two-pole high-pass rows.
    static func alpha(period: Int) -> Double {
        let sine = sin(Double.pi / Double(period))
        let beta = 2.415 * (2 * sine * sine)
        return sqrt((2 * beta).addingProduct(beta, beta)) - beta
    }

    mutating func update(
        _ input: Double, index: Int, numerator: (Double, Double, Double) -> Double
    ) -> Double {
        if index == 0 {
            previousInput = input
            olderInput = input
            previousOutput = passesConstant ? input : 0
            olderOutput = previousOutput
        }
        let weightedInput = inputGain * numerator(input, previousInput, olderInput)
        let output = weightedInput.addingProduct(secondFeedback, olderOutput)
            .addingProduct(firstFeedback, previousOutput)
        olderInput = previousInput
        previousInput = input
        olderOutput = previousOutput
        previousOutput = output
        return output
    }
}
