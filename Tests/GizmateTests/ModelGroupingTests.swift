import XCTest
@testable import Gizmate

final class ModelGroupingTests: XCTestCase {
    private func model(_ id: String) -> LLMModel {
        LLMModel(id: id, shortName: id, displayName: id,
                 backend: .ollama(requiresAccount: false), supportsImages: false)
    }

    func testReadyModelsFloatUpAndRestStayGrouped() {
        let a = model("a"), b = model("b"), c = model("c"), d = model("d")
        let groups = [
            ModelGrouping.Group(title: "Local", models: [a, b]),
            ModelGrouping.Group(title: "OpenAI", models: [c, d])
        ]
        let result = ModelGrouping.partition(groups: groups, readyIDs: ["a", "c"])

        XCTAssertEqual(result.ready.map(\.id), ["a", "c"], "usable models float into Ready, in input order")
        XCTAssertEqual(result.rest.map(\.title), ["Local", "OpenAI"])
        XCTAssertEqual(result.rest[0].models.map(\.id), ["b"])
        XCTAssertEqual(result.rest[1].models.map(\.id), ["d"])
    }

    func testFullyReadyGroupIsDropped() {
        let a = model("a"), b = model("b")
        let result = ModelGrouping.partition(
            groups: [ModelGrouping.Group(title: "Local", models: [a, b])],
            readyIDs: ["a", "b"])
        XCTAssertEqual(result.ready.map(\.id), ["a", "b"])
        XCTAssertTrue(result.rest.isEmpty, "a group with nothing left over is not shown")
    }

    func testNothingReadyKeepsEveryGroup() {
        let a = model("a"), b = model("b")
        let result = ModelGrouping.partition(
            groups: [ModelGrouping.Group(title: "Local", models: [a, b])],
            readyIDs: [])
        XCTAssertTrue(result.ready.isEmpty)
        XCTAssertEqual(result.rest, [ModelGrouping.Group(title: "Local", models: [a, b])])
    }
}

/// The chat's model popover and Settings › Models must read the same catalog.
/// The popover used to draw from the curated `LLMModel.all` floor, so every
/// model a provider's /models call discovered was visible in Settings and
/// absent from the chat — including the one Anthropic API-key model the user
/// wanted, while the Claude Code (OAuth) twin they were not signed into was
/// the only "Claude" on offer.
final class ModelCatalogTests: XCTestCase {
    func testEveryCloudProviderHasACatalogRow() {
        let titles = Set(ModelGrouping.catalog.map(\.title))
        for provider in CloudProvider.allCases {
            XCTAssertTrue(titles.contains(provider.displayName),
                          "\(provider) has no row in ModelGrouping.catalog")
        }
        XCTAssertTrue(titles.contains("Ollama (local)"))
        XCTAssertTrue(titles.contains("Ollama (cloud)"))
    }

    func testOfferedIncludesDiscoveredCloudModelsAndDropsEmptyProviders() {
        // Seed one API-key provider the way discovery does. Nothing curated
        // exists for `.anthropic`, so this row was empty before the fix.
        CloudModelCache.update(provider: .anthropic, models: [
            .init(id: "claude-opus-5", displayName: "Claude Opus 5")
        ])

        let offered = ModelGrouping.offered(for: .deep)
        let anthropic = offered.first { $0.title == CloudProvider.anthropic.displayName }

        XCTAssertEqual(anthropic?.models.map(\.id), ["claude-opus-5"],
                       "a discovered API-key model reaches the chat popover")
        XCTAssertTrue(offered.allSatisfy { !$0.models.isEmpty },
                      "a provider with nothing to offer is not a heading over nothing")
        XCTAssertTrue(offered.contains { $0.models.contains { $0.id == "gpt-oss:20b" } },
                      "the curated Ollama floor is still there")
    }

    func testOfferedRespectsTheScopeFilter() {
        let standard = ModelGrouping.offered(for: .standard)
        XCTAssertTrue(standard.flatMap(\.models).allSatisfy(\.supportsImages))
        XCTAssertFalse(standard.flatMap(\.models).contains { $0.id == "gpt-oss:20b" })
    }
}
