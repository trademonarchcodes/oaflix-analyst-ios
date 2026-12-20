import XCTest
@testable import OAFLIXAnalyst

final class PracticeFlowTests: XCTestCase {
    @MainActor private func waitForWork(_ store: AnalystStore) async throws {
        for _ in 0..<400 where store.busy {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertFalse(store.busy,"The native media operation did not finish in time")
        XCTAssertNil(store.error)
    }

    @MainActor func testEightStepPracticeAndRestartThroughActualMediaOperations() async throws {
        let suite = "practice-flow-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {defaults.removePersistentDomain(forName:suite)}
        let identity = Identity(account:Account(id:UUID().uuidString,email:"practice@example.invalid"),role:.superAdmin)
        let api = Backend(transport:{ _ in XCTFail("Practice must not contact the backend");throw CancellationError() },initialSession:nil,saveSession:{_ in},clearSession:{})
        let first=AnalystStore(api:api,identity:identity,walkthroughDefaults:defaults)
        defer {first.clear()}
        let guide=first.guide
        XCTAssertEqual(guide.current?.id,"analyst.dashboard")
        guide.advance();guide.skip()
        XCTAssertEqual(guide.current?.id,"analyst.dashboard")
        // Home navigation is the UI event; the remaining actions are real store operations.
        guide.record("workspace-opened",step:"analyst.dashboard");guide.advance()
        first.selectPracticeSample();try await waitForWork(first)
        XCTAssertNotNil(first.info);XCTAssertTrue(guide.complete)
        guide.advance();first.confirmPracticeDetails();XCTAssertTrue(guide.complete);guide.advance()
        first.analyze(includeSpeech:false);XCTAssertTrue(guide.complete)
        guide.advance();try await waitForWork(first);XCTAssertTrue(first.sampleAnalyzed)
        XCTAssertTrue(guide.complete);guide.advance()
        XCTAssertEqual(guide.current?.id,"analyst.review")
        first.clear()

        // New store, same account: the temporary workspace is gone, but saved
        // walkthrough progress survives. Recreate results without repeating IDs.
        let resumed=AnalystStore(api:api,identity:identity,walkthroughDefaults:defaults)
        defer {resumed.clear()}
        XCTAssertEqual(resumed.guide.current?.id,"analyst.review")
        XCTAssertEqual(AnalystWalkthrough.destination(step:"analyst.review",completed:false,sampleAnalyzed:false),1)
        resumed.reviewPracticeResults();XCTAssertFalse(resumed.guide.complete)
        resumed.selectPracticeSample();try await waitForWork(resumed)
        resumed.analyze(includeSpeech:false);try await waitForWork(resumed)
        resumed.reviewPracticeResults();XCTAssertTrue(resumed.guide.complete)
        resumed.guide.advance()
        resumed.acknowledgePracticeScene(start:2,end:1);XCTAssertFalse(resumed.guide.progress.hasEvidence("scenes-opened"))
        resumed.acknowledgePracticeScene(start:0,end:2)
        XCTAssertFalse(resumed.guide.complete)
        resumed.createClip(start:0,end:2);try await waitForWork(resumed)
        XCTAssertTrue(resumed.guide.complete)
        XCTAssertTrue(resumed.exports.contains{ $0.pathExtension=="mp4" && FileManager.default.fileExists(atPath:$0.path) })
        resumed.guide.advance()
        XCTAssertFalse(resumed.addPracticeCue("   "))
        XCTAssertTrue(resumed.addPracticeCue("Review the sample scene"))
        XCTAssertFalse(resumed.guide.complete)
        resumed.exportResults();XCTAssertNil(resumed.error)
        XCTAssertTrue(resumed.guide.complete)
        let srt=try XCTUnwrap(resumed.exports.first{$0.pathExtension=="srt"})
        XCTAssertTrue(try String(contentsOf:srt,encoding:.utf8).contains("Review the sample scene"))
        XCTAssertTrue(resumed.exports.contains{$0.pathExtension=="vtt"})
        resumed.guide.advance()
        XCTAssertNil(resumed.guide.current)
        XCTAssertNil(AnalystStore(api:api,identity:identity,walkthroughDefaults:defaults).guide.current)
    }

    func testRecoveryRoutingDoesNotJumpPastContinue() {
        XCTAssertEqual(AnalystWalkthrough.destination(step:"analyst.progress",completed:true,sampleAnalyzed:true),1)
        XCTAssertEqual(AnalystWalkthrough.destination(step:"analyst.review",completed:false,sampleAnalyzed:true),1)
        XCTAssertEqual(AnalystWalkthrough.destination(step:"analyst.review",completed:true,sampleAnalyzed:true),2)
        for step in ["analyst.shorts-scenes","analyst.subtitles-export"] {
            XCTAssertEqual(AnalystWalkthrough.destination(step:step,completed:false,sampleAnalyzed:false),1)
            XCTAssertEqual(AnalystWalkthrough.destination(step:step,completed:false,sampleAnalyzed:true),2)
        }
    }
}
