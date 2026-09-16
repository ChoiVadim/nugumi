import XCTest
@testable import Gizmate

final class AgentCorePermissionPolicyTests: XCTestCase {
    func testJustReadAllowsReadsAndBlocksEveryMutationClass() {
        let policy = AgentCorePermissionPolicy(configuration: .init(
            modelID: "model",
            reasoningEffort: .medium,
            permissionMode: .justRead,
            confirmBigActions: false
        ))
        XCTAssertEqual(policy.decision(for: .read), .allow)
        XCTAssertEqual(policy.decision(for: .reversibleWrite), .block("Just read allows inspection but does not allow changes."))
        XCTAssertEqual(policy.decision(for: .execute), .block("Just read allows inspection but does not allow changes."))
        XCTAssertEqual(policy.decision(for: .external), .block("Just read allows inspection but does not allow changes."))
        XCTAssertEqual(policy.decision(for: .destructive), .block("Just read allows inspection but does not allow changes."))
    }

    func testWorkWithCareAllowsReversibleWritesAndConfirmsRiskyWork() {
        let policy = AgentCorePermissionPolicy(configuration: .init(
            modelID: "model",
            reasoningEffort: .medium,
            permissionMode: .workWithCare,
            confirmBigActions: false
        ))
        XCTAssertEqual(policy.decision(for: .read), .allow)
        XCTAssertEqual(policy.decision(for: .reversibleWrite), .allow)
        XCTAssertEqual(policy.decision(for: .execute), .confirm("This action runs code or another gizmo."))
        XCTAssertEqual(policy.decision(for: .external), .confirm("This action affects something outside Gizmate."))
        XCTAssertEqual(policy.decision(for: .destructive), .confirm("This action deletes, disables, or replaces saved work."))
    }

    func testWorkAnywhereStillHonorsConfirmBigActions() {
        let unrestricted = AgentCorePermissionPolicy(configuration: .init(
            modelID: "model",
            reasoningEffort: .medium,
            permissionMode: .workAnywhere,
            confirmBigActions: false
        ))
        XCTAssertEqual(unrestricted.decision(for: .execute), .allow)
        XCTAssertEqual(unrestricted.decision(for: .external), .allow)
        XCTAssertEqual(unrestricted.decision(for: .destructive), .allow)

        let confirmed = AgentCorePermissionPolicy(configuration: .init(
            modelID: "model",
            reasoningEffort: .medium,
            permissionMode: .workAnywhere,
            confirmBigActions: true
        ))
        XCTAssertEqual(confirmed.decision(for: .execute), .allow)
        XCTAssertEqual(confirmed.decision(for: .external), .confirm("Confirm big actions is on."))
        XCTAssertEqual(confirmed.decision(for: .destructive), .confirm("Confirm big actions is on."))
    }

    func testHostMethodRiskIsExplicit() {
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("gizmos.list"), .read)
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("gizmos.stage"), .reversibleWrite)
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("gizmos.run"), .execute)
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("gizmos.delete"), .destructive)
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("workspace.apply"), .reversibleWrite)
        XCTAssertEqual(AgentCoreOperationRisk.forHostMethod("unknown.method"), .execute)
    }
}
