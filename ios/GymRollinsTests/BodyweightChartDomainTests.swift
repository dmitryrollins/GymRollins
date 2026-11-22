import Foundation
import GymData
import Testing
@testable import GymRollins

@Suite struct BodyweightChartDomainTests {
    private func entry(_ kg: Double) -> BodyweightEntry { BodyweightEntry(date: .now, weightKg: kg) }

    @Test func tightAroundTrendAndGoal() {
        let entries = [entry(81.0), entry(81.8)]
        let domain = BodyweightChartDomain.yDomain(entries: entries, goalKg: 85, unit: .kg)
        #expect(domain.lowerBound == 80.0)
        #expect(domain.upperBound == 86.0)
    }

    @Test func roundsOutwardToNearestHalf() {
        // min - 1 = 79.7 -> floors to 79.5; max + 1 = 82.9 -> ceils to 83.0.
        let entries = [entry(80.7), entry(81.9)]
        let domain = BodyweightChartDomain.yDomain(entries: entries, goalKg: nil, unit: .kg)
        #expect(domain.lowerBound == 79.5)
        #expect(domain.upperBound == 83.0)
    }

    @Test func singleEntryWithoutGoalStillPads() {
        let domain = BodyweightChartDomain.yDomain(entries: [entry(81.0)], goalKg: nil, unit: .kg)
        #expect(domain.lowerBound == 80.0)
        #expect(domain.upperBound == 82.0)
    }

    @Test func emptyFallsBackToUnitRange() {
        let domain = BodyweightChartDomain.yDomain(entries: [], goalKg: nil, unit: .kg)
        #expect(domain.lowerBound == 0)
        #expect(domain.upperBound == 1)
    }

    @Test func goalFarBelowEntriesStillIncludesGoal() {
        let domain = BodyweightChartDomain.yDomain(entries: [entry(95.0)], goalKg: 85.0, unit: .kg)
        #expect(domain.lowerBound == 84.0)
        #expect(domain.upperBound == 96.0)
    }

    @Test func yRangeInPounds() {
        // 77.0, 78.5 and 80 kg are 169.8, 173.1 and 176.4 lb; padded by 1 lb and rounded out to 0.5.
        let domain = BodyweightChartDomain.yDomain(entries: [entry(77.0), entry(78.5)], goalKg: 80, unit: .lb)
        #expect(domain.lowerBound == 168.5)
        #expect(domain.upperBound == 177.5)
    }
}
