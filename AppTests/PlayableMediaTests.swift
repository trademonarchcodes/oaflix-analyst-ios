import XCTest
import Foundation
import AVFoundation
@testable import OAFLIXAnalyst

final class PlayableMediaTests:XCTestCase{
    func testDownloadedVideoCanBeInspectedAndExportedAsPlayableClip() async throws{
        let bundle=Bundle(for:Self.self)
        let fixture=try XCTUnwrap(bundle.url(forResource:"analysis-fixture",withExtension:"mp4") ?? bundle.url(forResource:"analysis-fixture",withExtension:"mp4",subdirectory:"TestFixtures"))
        let workspace=try AnalysisWorkspace.create()
        defer {try? AnalysisWorkspace.clean(workspace)}
        let engine=MediaEngine(download:{url in
            let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
            try FileManager.default.copyItem(at:fixture,to:temp)
            return(temp,HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"video/mp4"])!)
        })
        let local=try await engine.importRemote(URL(string:"https://example.invalid/review.mp4")!,to:workspace)
        XCTAssertTrue(local.isFileURL)
        let info=try await engine.inspect(local,name:"Fixture")
        XCTAssertEqual(info.width,320);XCTAssertEqual(info.height,180)
        XCTAssertEqual(info.duration,6,accuracy:0.2)
        XCTAssertTrue(info.hasAudio)
        let asset=AVURLAsset(url:local)
        let playable=try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let scenes=try await engine.sceneScan(local,info:info,report:{_ in})
        XCTAssertFalse(scenes.isEmpty,"Black-to-white fixture contains a sampled scene change.")
        let clip=try await engine.exportClip(local,workspace:workspace,start:1,end:3,duration:info.duration)
        let clipInfo=try await engine.inspect(clip,name:"Exported clip")
        XCTAssertEqual(clipInfo.duration,2,accuracy:0.5)
        XCTAssertTrue(FileManager.default.fileExists(atPath:local.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:fixture.path))
    }
    func testDownloadRejectsHTTPFailure() async throws{
        let workspace=try AnalysisWorkspace.create();defer{try? AnalysisWorkspace.clean(workspace)}
        let engine=MediaEngine(download:{url in
            let temp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try Data("denied".utf8).write(to:temp)
            return(temp,HTTPURLResponse(url:url,statusCode:403,httpVersion:nil,headerFields:nil)!)
        })
        do{_=try await engine.importRemote(URL(string:"https://example.invalid/review.mp4")!,to:workspace);XCTFail("HTTP failure must not be treated as a playable download.")}catch{}
    }
}
