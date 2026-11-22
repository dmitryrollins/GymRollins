import Foundation
import Testing
@testable import GymCore

@Suite struct WeightFormatterTests {
    @Test func convertsBothWays() {
        #expect(abs(UnitConverter.toKg(140, from: .lb) - 63.5029318) < 0.0001)
        #expect(abs(UnitConverter.fromKg(63.5029318, to: .lb) - 140) < 0.0001)
        #expect(UnitConverter.toKg(20, from: .kg) == 20)
    }

    @Test func formatsPrimaryAndSecondary() {
        #expect(WeightFormatter.format(kg: 63.5029318, unit: .lb) == "140 lb (63.5 kg)")
        #expect(WeightFormatter.format(kg: 20, unit: .kg) == "20 kg (44.1 lb)")
        #expect(WeightFormatter.format(kg: 12.4737954, unit: .lb) == "27.5 lb (12.5 kg)")
    }

    @Test func formatsPrimaryOnly() {
        #expect(WeightFormatter.format(kg: 63.5029318, unit: .lb, includeSecondary: false) == "140 lb")
    }

    @Test func numberTrimsTrailingZero() {
        #expect(WeightFormatter.number(81.0) == "81")
        #expect(WeightFormatter.number(81.04) == "81")
        #expect(WeightFormatter.number(81.06) == "81.1")
    }

    @Test func volumeIsWholeAndGroupedInTheUnit() {
        let us = Locale(identifier: "en_US")
        #expect(WeightFormatter.volume(kg: 2268, unit: .lb, locale: us) == "5,000 lb")
        #expect(WeightFormatter.volume(kg: 12_345.4, unit: .kg, locale: us) == "12,345 kg")
    }

    @Test func everyTenthOfAPoundSurvivesTheKgRoundTrip() {
        for tenth in 662...6613 {   // 66.2-661.3 lb, the bodyweight range
            let lb = Double(tenth) / 10
            #expect(WeightFormatter.number(UnitConverter.fromKg(UnitConverter.toKg(lb, from: .lb), to: .lb)) == WeightFormatter.number(lb))
        }
    }
}
