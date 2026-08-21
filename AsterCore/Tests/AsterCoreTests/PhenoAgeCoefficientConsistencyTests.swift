import Foundation
import Testing

@testable import AsterCore

/// 把「显示给用户的系数」和「真正参与计算的系数」绑在一起。
///
/// 九个 Levine 系数现在写了两份：`PhenoAgeBiomarker.phenoAgeCoefficient`
/// 是界面上展示的，`PhenoAgeCalculator.calculate` 里的 linearPredictor 是
/// 真正算分的。两份之间没有任何东西把它们绑住——任一边漂移，界面就会显示
/// 一个跟实际计算不符的系数，而这恰恰是这个项目最不该犯的错：
/// 显示值与真实值分家，且看起来完全正常。
///
/// 不改实现、不做重构，只用行为把它们钉在一起：linearPredictor 对每个
/// 生物标志物是线性的（CRP 那项是 ln 后线性），所以扰动单项、观察结果变化，
/// 就能反推出计算里实际用的系数，再和展示用的那份比。
///
/// 这条测试的价值在于**它会因为任何一边被单独改动而变红**。
@Suite("PhenoAge 系数两份一致")
struct PhenoAgeCoefficientConsistencyTests {
    /// 一组处在方程定义域中段的输入。取值本身不重要，重要的是扰动后
    /// 仍然落在 mortality ∈ (0,1) 里，否则 calculate 会返回 nil。
    private var baseline: PhenoAgeInputs {
        PhenoAgeInputs(values: [
            .albumin: 42,
            .creatinine: 79.56,
            .glucose: 85.0 / 18.0,
            .cReactiveProtein: 0.5,
            .lymphocytePercentage: 30,
            .meanCellVolume: 89,
            .redCellDistributionWidth: 12.5,
            .alkalinePhosphatase: 65,
            .whiteBloodCellCount: 6.2,
        ])
    }

    private let age = 45.0

    /// 从表型年龄反推 linearPredictor。
    ///
    /// calculate 的后半段是一串确定的单调变换：
    /// mortality = 1 − exp(−exp(lp)·(exp(120γ)−1)/γ)，
    /// phenoAge = 141.50225 + ln(−0.00553·ln(1−mortality)) / 0.090165
    /// 逐步反解即可。这里不复制系数，只复制那两个常量——它们是变换的一部分，
    /// 不是被测对象。
    private func linearPredictor(fromPhenoAge phenoAge: Double) -> Double {
        let gamma = 0.0076927
        let inner = exp((phenoAge - 141.50225) * 0.090165)
        let mortality = 1 - exp(-inner / 0.00553)
        return log(-log(1 - mortality) * gamma / (exp(120 * gamma) - 1))
    }

    private func linearPredictor(for inputs: PhenoAgeInputs) throws -> Double {
        let phenoAge = try #require(
            PhenoAgeCalculator.calculate(chronologicalAge: age, inputs: inputs)
        )
        return linearPredictor(fromPhenoAge: phenoAge)
    }

    @Test("展示用的系数就是计算里真正用的那个")
    func displayedCoefficientsMatchTheEquation() throws {
        let reference = try linearPredictor(for: baseline)

        for biomarker in PhenoAgeBiomarker.allCases {
            var perturbed = baseline
            let original = try #require(perturbed[biomarker])

            // CRP 在方程里取 ln，所以扰动要落在 ln 尺度上才能线性反推；
            // 其余各项直接加一个绝对增量。
            let isLogScale = biomarker == .cReactiveProtein
            let delta: Double
            if isLogScale {
                perturbed[biomarker] = original * M_E  // ln 增加 1
                delta = 1
            } else {
                let step = original * 0.1
                perturbed[biomarker] = original + step
                delta = step
            }

            let moved = try linearPredictor(for: perturbed)
            let observed = (moved - reference) / delta

            #expect(
                abs(observed - biomarker.phenoAgeCoefficient) < 1e-6,
                """
                \(biomarker) 的展示系数与计算不符：\
                展示 \(biomarker.phenoAgeCoefficient)，计算里实际是 \(observed)。\
                两份系数之一被改过而另一份没跟上——界面会显示一个假的数。
                """
            )
        }
    }

    @Test("系数的正负与「变高会让表型年龄变大吗」一致")
    func signMatchesDirection() {
        for biomarker in PhenoAgeBiomarker.allCases {
            let coefficient = biomarker.phenoAgeCoefficient
            #expect(coefficient != 0, "\(biomarker) 系数为 0 说明它没进方程")
            // 方向是给用户看的结论，系数是它的依据。两者反了比都没有更糟。
            #expect(
                (coefficient > 0) == biomarker.raisesPhenoAgeWhenHigher,
                "\(biomarker) 的方向与系数正负不一致"
            )
        }
    }
}
