import Foundation

// Test entry point. Each suite lives in its own file and exposes
// `run<Name>Tests() -> [String]` (failure descriptions; empty = pass).
// Schedule/chat suites are appended during M3/M4 integration.

@discardableResult
func report(_ name: String, _ failures: [String]) -> Bool {
    if failures.isEmpty {
        print("  ✓ \(name)")
    } else {
        print("  ✗ \(name) — \(failures.count) failure(s):")
        for f in failures { print("      • \(f)") }
    }
    return failures.isEmpty
}

var allOk = true
allOk = report("ThrowPhysics", runThrowPhysicsTests()) && allOk
allOk = report("PettingDetector", runPettingDetectorTests()) && allOk
allOk = report("ExitAnimation", runExitAnimationTests()) && allOk
allOk = report("BehaviorFSM", runBehaviorFSMTests()) && allOk
allOk = report("MeetingState", runMeetingStateTests()) && allOk
allOk = report("WellnessNudger", runWellnessNudgerTests()) && allOk
allOk = report("Settings persistence", runSettingsTests()) && allOk
allOk = report("Settings recovery (never lose settings)", runSettingsRecoveryTests()) && allOk
allOk = report("Pet artwork + Pet tab", runPetArtworkTests()) && allOk
allOk = report("Activities (eat, drink, nap, swing, hill, tail)", runActivityTests()) && allOk
allOk = report("Update checker", runUpdateCheckerTests()) && allOk
allOk = report("Permissions + Setup tab", runPermissionsTests()) && allOk
allOk = report("ScheduleEngine + ChromeProfiles + UndoBar", runScheduleEngineTests()) && allOk
allOk = report("SafetyRails", runSafetyRailsTests()) && allOk
allOk = report("AuditLog", runAuditLogTests()) && allOk
allOk = report("AppCatalog", runAppCatalogTests()) && allOk
allOk = report("Chat gating + registry routing", runChatGatingTests()) && allOk
allOk = report("ProviderRegistry + Availability", runProviderRegistryTests()) && allOk
allOk = report("HermesCLI provider", runHermesCLIProviderTests()) && allOk
allOk = report("Panel levels (Dock perch z-order)", runPanelLevelTests()) && allOk
allOk = report("Platform physics (icon perching)", runPlatformPhysicsTests()) && allOk
allOk = report("Platform FSM (stand / drop / stroll)", runPlatformFSMTests()) && allOk
allOk = report("Desktop icons (AX position source)", runDesktopIconTests()) && allOk
allOk = report("Dock floor (true-floor model)", runDockFloorTests()) && allOk
allOk = report("Keep awake (built-in caffeinate)", runKeepAwakeTests()) && allOk

print("")
if allOk {
    print("ALL TESTS PASSED")
    exit(0)
} else {
    print("FAILURES PRESENT")
    exit(1)
}
