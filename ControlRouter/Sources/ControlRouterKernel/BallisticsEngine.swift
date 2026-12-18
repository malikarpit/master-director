import Foundation
import ControlRouterCore

/// Mathematical ballistics engine evaluating parametric transfer curves and scaling outputs.
public struct BallisticsEngine: Sendable {

    /// Transforms normalized input value x in [0.0, 1.0] using the specified conditioning profile.
    public static func evaluate(input: Float, profile: ConditioningProfile) -> Float {
        let clampedInput = max(0.0, min(1.0, input))

        // 1. Invert if requested
        let normalized = profile.isInverted ? (1.0 - clampedInput) : clampedInput

        // 2. Apply Curve Transfer Function
        let curved: Float
        switch profile.curve {
        case .linear:
            curved = normalized

        case .audioLogarithmic:
            curved = evaluateAudioLogarithmic(normalized)

        case .exponential(let gamma):
            let exp = max(0.01, gamma)
            curved = pow(normalized, exp)

        case .sigmoid(let steepness):
            curved = evaluateSigmoid(normalized, k: max(0.5, steepness))

        case .cubicBezier(let p1x, let p1y, let p2x, let p2y):
            curved = evaluateCubicBezier(normalized, p1x: p1x, p1y: p1y, p2x: p2x, p2y: p2y)
        }

        // 3. Map to Target Output Range [outputMin, outputMax]
        let outRange = profile.outputMax - profile.outputMin
        return profile.outputMin + (curved * outRange)
    }

    // MARK: - Curve Implementations

    /// Audio studio decibel taper fader curve: unity gain (1.0) placed at 0.85 travel.
    private static func evaluateAudioLogarithmic(_ x: Float) -> Float {
        guard x > 0.0 else { return 0.0 }
        if x <= 0.85 {
            let db = (x * 40.0) - 34.0
            return pow(10.0, db / 20.0)
        }
        let db = ((x - 0.85) / 0.15) * 6.0
        return pow(10.0, db / 20.0)
    }

    /// Normalized Sigmoidal S-Curve.
    private static func evaluateSigmoid(_ x: Float, k: Float) -> Float {
        let s = 1.0 / (1.0 + exp(-k * (x - 0.5)))
        let s0 = 1.0 / (1.0 + exp(k * 0.5))
        let s1 = 1.0 / (1.0 + exp(-k * 0.5))
        return max(0.0, min(1.0, (s - s0) / (s1 - s0)))
    }

    /// Solves parametric cubic Bezier curve for input x via Newton-Raphson iteration.
    private static func evaluateCubicBezier(
        _ targetX: Float,
        p1x: Float,
        p1y: Float,
        p2x: Float,
        p2y: Float
    ) -> Float {
        guard targetX > 0.0 else { return 0.0 }
        guard targetX < 1.0 else { return 1.0 }

        // Solve for parameter t such that B_x(t) = targetX
        var t: Float = targetX
        for _ in 0..<5 {
            let mt = 1.0 - t
            let currentX = (3.0 * mt * mt * t * p1x) +
                           (3.0 * mt * t * t * p2x) +
                           (t * t * t)

            let dx = (3.0 * mt * mt * p1x) +
                     (6.0 * mt * t * (p2x - p1x)) +
                     (3.0 * t * t * (1.0 - p2x))

            guard abs(dx) > 1e-6 else { break }
            let error = currentX - targetX
            t -= error / dx
            t = max(0.0, min(1.0, t))
        }

        // Evaluate B_y(t)
        let mt = 1.0 - t
        let y = (3.0 * mt * mt * t * p1y) +
                (3.0 * mt * t * t * p2y) +
                (t * t * t)

        return max(0.0, min(1.0, y))
    }
}
