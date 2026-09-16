import Foundation
import GizmateToolAgentCore

/// The `locale` acquisition: the Mac's Language & Region settings as one
/// record, asking nobody anything.
///
/// tester1 round 15, request 3: "today's weather for my city" had no
/// locale, so the units were a guess and the city was read off the time
/// zone's name. This carries what the Mac already knows: the locale, its
/// language and the preferred languages, the region, the time zone and its
/// offset, the measurement system and temperature unit, the hour cycle,
/// the currency, the first weekday and the decimal separator. It says
/// nothing about where the person is: Gizmate holds no location, on
/// purpose (the Wi-Fi decision), so a request that needs a place asks the
/// person once through an `ask` port and keeps the answer in state.
enum LocaleAcquisition {
    static let acquisition = "locale"

    /// What the record carries, for the guide and the diagnostics.
    static let shape = "{identifier, language, languages, region, timeZone, utcOffset, measurementSystem, temperatureUnit, uses24HourTime, currency, firstWeekday, decimalSeparator}"

    /// System Settings › General › Language & Region › Temperature, in the
    /// global defaults domain: "Celsius" or "Fahrenheit", absent until the
    /// person changes it from the region's default.
    static let temperatureDefaultsKey = "AppleTemperatureUnit"

    static func value(locale: Locale = .current, timeZone: TimeZone = .current,
                      preferredLanguages: [String] = Locale.preferredLanguages,
                      temperatureSetting: String? = UserDefaults.standard.string(forKey: temperatureDefaultsKey),
                      now: Date = Date()) -> GizmoValueV2 {
        let offset = timeZone.secondsFromGMT(for: now)
        let utc = String(format: "%@%02d:%02d", offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset) % 3600 / 60)
        let system: String = switch locale.measurementSystem {
        case .us: "us"
        case .uk: "uk"
        default: "metric"
        }
        let fahrenheit = temperatureSetting.map { $0.caseInsensitiveCompare("Fahrenheit") == .orderedSame } ?? (system == "us")
        let twentyFour = [Locale.HourCycle.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle)
        var record: [String: GizmoValueV2] = [
            "identifier": .string(locale.identifier),
            "languages": .array(preferredLanguages.map(GizmoValueV2.string)),
            "timeZone": .string(timeZone.identifier),
            "utcOffset": .string(utc),
            "measurementSystem": .string(system),
            "temperatureUnit": .string(fahrenheit ? "fahrenheit" : "celsius"),
            "uses24HourTime": .bool(twentyFour),
            "firstWeekday": .string(weekdayNames[locale.firstDayOfWeek] ?? locale.firstDayOfWeek.rawValue),
            "decimalSeparator": .string(locale.decimalSeparator ?? "."),
        ]
        if let language = locale.language.languageCode?.identifier { record["language"] = .string(language) }
        if let region = locale.region?.identifier { record["region"] = .string(region) }
        if let currency = locale.currency?.identifier { record["currency"] = .string(currency) }
        return .object(record)
    }

    private static let weekdayNames: [Locale.Weekday: String] = [
        .sunday: "sunday", .monday: "monday", .tuesday: "tuesday", .wednesday: "wednesday",
        .thursday: "thursday", .friday: "friday", .saturday: "saturday",
    ]
}
