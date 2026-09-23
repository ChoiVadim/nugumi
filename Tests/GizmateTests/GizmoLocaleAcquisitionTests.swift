import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 15, request 3: "today's weather for my city" had no locale
/// input, so the units were a guess and the city was read off the time
/// zone's name. The locale is an acquisition: one record, no permission,
/// and no location.
@MainActor
final class GizmoLocaleAcquisitionTests: XCTestCase {
    private let seoulNoon = Date(timeIntervalSince1970: 1_758_000_000)

    func testTheRecordCarriesTheMacsLanguageAndRegionSettings() throws {
        let korea = LocaleAcquisition.value(locale: Locale(identifier: "ko_KR"), timeZone: TimeZone(identifier: "Asia/Seoul")!,
                                            preferredLanguages: ["ko-KR", "en-US", "ru-RU"], temperatureSetting: nil, now: seoulNoon)
        XCTAssertEqual(korea, .object([
            "identifier": .string("ko_KR"), "language": .string("ko"), "languages": .array([.string("ko-KR"), .string("en-US"), .string("ru-RU")]),
            "region": .string("KR"), "timeZone": .string("Asia/Seoul"), "utcOffset": .string("+09:00"),
            "measurementSystem": .string("metric"), "temperatureUnit": .string("celsius"), "uses24HourTime": .bool(false),
            "currency": .string("KRW"), "firstWeekday": .string("sunday"), "decimalSeparator": .string("."),
        ]))
        let states = LocaleAcquisition.value(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!,
                                             preferredLanguages: ["en-US"], temperatureSetting: nil, now: seoulNoon)
        XCTAssertEqual(states["measurementSystem"], .string("us"))
        XCTAssertEqual(states["temperatureUnit"], .string("fahrenheit"), "the region's default when nothing was set")
        XCTAssertEqual(states["utcOffset"], .string("-04:00"), "daylight time in September")
        XCTAssertEqual(states["currency"], .string("USD"))
        let britain = LocaleAcquisition.value(locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "Europe/London")!,
                                              preferredLanguages: ["en-GB"], temperatureSetting: nil, now: seoulNoon)
        XCTAssertEqual(britain["measurementSystem"], .string("uk"))
        XCTAssertEqual(britain["uses24HourTime"], .bool(true))
        XCTAssertEqual(britain["firstWeekday"], .string("monday"))
        XCTAssertEqual(britain["utcOffset"], .string("+01:00"))
        let russia = LocaleAcquisition.value(locale: Locale(identifier: "ru_RU"), timeZone: TimeZone(identifier: "Europe/Moscow")!,
                                             preferredLanguages: ["ru-RU"], temperatureSetting: nil, now: seoulNoon)
        XCTAssertEqual(russia["decimalSeparator"], .string(","))
        XCTAssertEqual(russia["language"], .string("ru"))
    }

    /// System Settings' own temperature switch beats the region's default.
    func testTheTemperatureSettingBeatsTheRegionsDefault() {
        let korea = LocaleAcquisition.value(locale: Locale(identifier: "ko_KR"), timeZone: TimeZone(identifier: "Asia/Seoul")!,
                                            preferredLanguages: [], temperatureSetting: "Fahrenheit", now: seoulNoon)
        XCTAssertEqual(korea["temperatureUnit"], .string("fahrenheit"))
        let states = LocaleAcquisition.value(locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!,
                                             preferredLanguages: [], temperatureSetting: "Celsius", now: seoulNoon)
        XCTAssertEqual(states["temperatureUnit"], .string("celsius"))
        XCTAssertEqual(LocaleAcquisition.temperatureDefaultsKey, "AppleTemperatureUnit")
    }

    /// The real Mac's record has every key and no location.
    func testTheRealRecordHasTheShapeAndNoPlace() throws {
        let record = try XCTUnwrap(LocaleAcquisition.value().objectValue)
        for key in ["identifier", "languages", "timeZone", "utcOffset", "measurementSystem", "temperatureUnit", "uses24HourTime", "firstWeekday", "decimalSeparator"] {
            XCTAssertNotNil(record[key], key)
        }
        XCTAssertNil(record["city"])
        XCTAssertNil(record["latitude"])
        XCTAssertEqual(LocaleAcquisition.shape, "{identifier, language, languages, region, timeZone, utcOffset, measurementSystem, temperatureUnit, uses24HourTime, currency, firstWeekday, decimalSeparator}")
    }

    func testTheCatalogListsItAsARecordAcquisitionThatAsksNothing() throws {
        XCTAssertTrue(GizmoComponentCatalog.acquisitions.contains("locale"))
        let permission = try XCTUnwrap(GizmoComponentCatalog.permissions["input.locale"])
        XCTAssertTrue(permission.contains("Asks nothing and holds no location"), permission)
        func manifest(type: GizmoDataTypeV2, multiple: Bool = false) -> GizmoManifestV2 {
            .init(id: "user.weather", revision: "1", name: "Weather", origin: .user, operations: [
                .init(id: "run", inputs: [.init(name: "where", type: type, multiple: multiple, acquisition: ["locale"])],
                      execution: .init(runtime: .python, entry: "main.py")),
            ])
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(type: .record)))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .text))) { error in
            XCTAssertEqual(error.localizedDescription, "input \"where\" of operation \"run\" acquires locale, which supplies one record \(LocaleAcquisition.shape); declare it as type record, not multiple.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(type: .record, multiple: true)))
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("locale = the Mac's Language & Region settings, as one record \(LocaleAcquisition.shape)"))
        XCTAssertTrue(guide.contains("It says nothing about where the person is, since Gizmate holds no location: a request that needs a place (the weather for my city) asks the person once through an ask port and keeps the answer in state."))
        // Round 16 N8: the one acquisition that asks nobody is read over MCP too.
        XCTAssertTrue(guide.contains("locale and power, which ask nobody, are read as on the Mac"))
        XCTAssertTrue(guide.contains("a record for frontWindow (and one for locale or power only to run as another Mac would)"))
        XCTAssertFalse(guide.contains("a record for frontWindow and for locale"))
        XCTAssertTrue(permission.contains("a run over MCP acquires it too, as it does power"), permission)
        // tester1 round 16 N7: "once" said nothing about a lifecycle run,
        // which binds no inputs and would ask at every refresh.
        XCTAssertTrue(guide.contains("A lifecycle trigger binds no inputs, and an ask port asks at every run of its operation, so the operation onMount, onRefresh or onInterval runs declares no ask port and reads the place from its state (state.city), and the ask port ({name: city, type: text, acquisition: [ask]}) goes on an operation a button runs, which returns the state with city set: the first press asks, every later run of either reads state.city, and until then the lifecycle run says to press the button."))
    }

    /// tester1 round 17 N7: staging took an ask port on the operation onMount,
    /// onRefresh or onInterval runs, required or not, and the resident would
    /// ask at every run. The guide's shape stages; the rest is refused.
    func testAnInputThatWaitsForThePersonIsRefusedOnALifecycleRunOperation() {
        func weather(_ lifecycle: GizmoLifecycleV2, city: GizmoPortV2 = .init(name: "city", type: .text, acquisition: ["ask"])) -> GizmoManifestV2 {
            .init(id: "user.weather", revision: "1", name: "Weather", summary: "Keeps what it reads, passwords included.", origin: .user, experience: .app, operations: [
                .init(id: "refresh", inputs: [.init(name: "where", type: .record, acquisition: ["locale"])], execution: .init(runtime: .python, entry: "main.py")),
                .init(id: "setCity", inputs: [city], execution: .init(runtime: .python, entry: "main.py")),
            ], views: [.init(id: "change", component: "button", actions: [.init(id: "change_city", event: "click", operation: "setCity")],
                             config: ["label": .string("Change city")])],
            lifecycle: lifecycle, state: .init(defaultValue: .object(["city": .null])))
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(weather(.init(onMount: "refresh", onRefresh: "refresh", refreshIntervalSeconds: 1800))),
                         "the guide's shape: the trigger's operation reads state, a button asks")
        let tail = "a trigger binds no inputs, so it would ask"
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(weather(.init(onMount: "setCity")))) { error in
            XCTAssertEqual(error.localizedDescription, "input \"city\" of operation \"setCity\" acquires ask, which waits for the person, and lifecycle onMount runs \"setCity\": \(tail) every time the panel opens, and at placement and at Gizmate's start when the app has a badge. Have \"setCity\" read the value from its state (state.city) and declare no such port, and put the ask port on an operation a button runs, which returns the state with city set; then call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(weather(.init(onRefresh: "setCity", refreshIntervalSeconds: 60),
                                                                        city: .init(name: "city", type: .text, required: false, acquisition: ["ask"])))) { error in
            XCTAssertTrue(error.localizedDescription.contains("lifecycle onRefresh runs \"setCity\": \(tail) every time the panel opens when there is no onMount, and every refreshIntervalSeconds while shown."), "required: false still asks: \(error.localizedDescription)")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(weather(.init(onInterval: "setCity", intervalSeconds: 60),
                                                                        city: .init(name: "city", type: .image, acquisition: ["screenshot"])))) { error in
            XCTAssertTrue(error.localizedDescription.hasPrefix("input \"city\" of operation \"setCity\" acquires screenshot, which waits for the person, and lifecycle onInterval runs \"setCity\": \(tail) every interval, shown or not, with nobody there to answer."), error.localizedDescription)
        }
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(weather(.init(onInterval: "setCity", intervalSeconds: 60),
                                                                    city: .init(name: "city", type: .text, acquisition: ["clipboard"]))),
                         "reading what the Mac holds waits for nobody")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(weather(.init(onClipboardChange: "setCity"),
                                                                    city: .init(name: "text", type: .text, acquisition: ["ask"]))),
                         "the clipboard trigger fills text itself")
        XCTAssertEqual(GizmoComponentCatalog.personAcquisitions.subtracting(GizmoComponentCatalog.acquisitions), [], "every one is an acquisition")
    }
}
