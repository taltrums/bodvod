// Central registry of test suites.
//
// Explicit rather than auto-discovered: Swift has no test reflection outside
// XCTest, and an explicit list means a suite can never silently stop running.
let allSuites: [TestSuite] = [
    harnessSuite,
    modelSuite,
    aboutYouSuite,
    catalogSuite,
    strengthSuite,
    recoverySuite,
    healthSuite,
    progressionSuite,
    storeSuite,
    recordsSuite,
    generatorSuite,
    focusSuite,
    infoSuite,
    planningSuite,
    historySuite,
    workoutSuite,
    hardeningSuite,
    securitySuite,
    transferSuite,
    progressSuite,
    shareSuite,
    tipPromptSuite,
    characterSuite,
    heroArcSuite,
    extrasSuite,
    scheduleSuite,
    voiceSuite,
    coachSuite,
]
