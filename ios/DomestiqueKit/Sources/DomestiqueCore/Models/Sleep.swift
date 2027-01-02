import Foundation

// Sleep from Whoop, and the trends and evening comparisons built on it
// (internal/store/activities.go, internal/sleep).

/// What Whoop says tonight's need is made of.
public struct SleepNeed: Codable, Hashable, Sendable {
    public var baselineS: Int
    public var debtS: Int
    public var strainS: Int
    /// Negative: a nap took some off.
    public var napS: Int

    enum CodingKeys: String, CodingKey {
        case baselineS = "baseline_s"
        case debtS = "debt_s"
        case strainS = "strain_s"
        case napS = "nap_s"
    }
}

/// A night or nap as stored, with everything Whoop scored.
public struct Sleep: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The wake-up date.
    public var date: String
    public var startAt: Int64
    public var endAt: Int64
    public var asleepS: Int
    public var performance: Int?
    public var source: String
    public var nap: Bool
    public var inBedS: Int
    public var awakeS: Int
    public var lightS: Int
    public var deepS: Int
    public var remS: Int
    public var noDataS: Int
    public var disturbances: Int?
    public var cycles: Int?
    public var respiratoryRate: Double?
    public var efficiency: Int?
    public var consistency: Int?
    public var need: SleepNeed?

    enum CodingKeys: String, CodingKey {
        case id, date, performance, source, nap, disturbances, cycles, efficiency, consistency, need
        case startAt = "start_at"
        case endAt = "end_at"
        case asleepS = "asleep_s"
        case inBedS = "in_bed_s"
        case awakeS = "awake_s"
        case lightS = "light_s"
        case deepS = "deep_s"
        case remS = "rem_s"
        case noDataS = "no_data_s"
        case respiratoryRate = "respiratory_rate"
    }
}

/// GET /v1/sleep: nights and naps between two dates.
public struct SleepRange: Codable, Hashable, Sendable {
    public var from: String
    public var to: String
    @OrEmpty public var nights: [Sleep]
    @OrEmpty public var naps: [Sleep]
}

public struct SleepNight: Codable, Hashable, Sendable {
    /// The wake-up date.
    public var date: String
    public var asleepS: Int
    /// Whoop's whole need; absent when not scored.
    public var needS: Int?
    /// The part of need that is the athlete's norm.
    public var baselineS: Int?
    /// "23:12", local.
    public var bed: String
    public var wake: String
    public var efficiency: Int?

    enum CodingKeys: String, CodingKey {
        case date, bed, wake, efficiency
        case asleepS = "asleep_s"
        case needS = "need_s"
        case baselineS = "baseline_s"
    }
}

/// A usual clock time and how much it wanders.
public struct SleepClock: Codable, Hashable, Sendable {
    /// "23:10".
    public var median: String
    /// Median minutes from it.
    public var spreadMin: Int
    public var nights: Int

    enum CodingKeys: String, CodingKey {
        case median, nights
        case spreadMin = "spread_min"
    }
}

public struct SleepDebt: Codable, Hashable, Sendable {
    /// Never below zero.
    public var s: Int
    /// Nights with a baseline among the seven.
    public var nights: Int
}

public struct SleepNorms: Codable, Hashable, Sendable {
    public var nights: Int
    public var respiratoryRate: Double?
    public var deepS: Int
    public var remS: Int
    public var efficiency: Int?

    enum CodingKeys: String, CodingKey {
        case nights, efficiency
        case respiratoryRate = "respiratory_rate"
        case deepS = "deep_s"
        case remS = "rem_s"
    }
}

public struct SleepSide: Codable, Hashable, Sendable {
    public var nights: Int
    public var median: Double
}

public struct SleepCompare: Codable, Hashable, Sendable {
    public var with: SleepSide
    public var without: SleepSide
    public var ready: Bool
}

public struct EveningSide: Codable, Hashable, Sendable {
    public var nights: Int
    public var asleepH: Double
    public var efficiency: Double?
    /// The next morning's recovery %.
    public var recovery: Double?

    enum CodingKeys: String, CodingKey {
        case nights, efficiency, recovery
        case asleepH = "asleep_h"
    }
}

/// Nights after an evening item against nights without it.
public struct EveningCompare: Codable, Hashable, Sendable {
    public var key: String
    public var label: String
    public var with: EveningSide
    public var without: EveningSide
    public var ready: Bool
}

/// How far Whoop's scored need came out from the bedtime estimate.
public struct EstimateCheck: Codable, Hashable, Sendable {
    public var nights: Int
    /// Positive: Whoop scored more than estimated.
    public var offS: Int

    enum CodingKeys: String, CodingKey {
        case nights
        case offS = "off_s"
    }
}

/// GET /v1/sleep/trends.
public struct SleepTrends: Codable, Hashable, Sendable {
    public var weeks: Int
    public var last: Sleep?
    @OrEmpty public var lastNaps: [Sleep]
    public var norms: SleepNorms
    @OrEmpty public var nights: [SleepNight]
    public var avgAsleepS: Int
    public var avgNeedS: Int?
    /// The usual need, which the screen leads with.
    public var avgBaselineS: Int?
    public var bed: SleepClock
    public var wake: SleepClock
    public var debt: SleepDebt
    /// Next-morning recovery %, after a short night or not.
    public var shortNights: SleepCompare
    /// Hours asleep, after a heavy day or not.
    public var heavyDays: SleepCompare
    public var shortNightS: Int
    public var heavyDayLoad: Double
    @OrEmpty public var evenings: [EveningCompare]
    public var eveningsLogged: Int
    public var minEvening: Int
    public var estimates: EstimateCheck

    enum CodingKeys: String, CodingKey {
        case weeks, last, norms, nights, bed, wake, debt, evenings, estimates
        case lastNaps = "last_naps"
        case avgAsleepS = "avg_asleep_s"
        case avgNeedS = "avg_need_s"
        case avgBaselineS = "avg_baseline_s"
        case shortNights = "short_nights"
        case heavyDays = "heavy_days"
        case shortNightS = "short_night_s"
        case heavyDayLoad = "heavy_day_load"
        case eveningsLogged = "evenings_logged"
        case minEvening = "min_evening"
    }
}
