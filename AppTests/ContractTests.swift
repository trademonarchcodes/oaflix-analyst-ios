import Foundation
import XCTest
@testable import OAFLIXAnalyst
final class ContractTests:XCTestCase{
    func testSubtitleTimingAndGrouping(){
        let sample=[SubtitleCue(start:1.234,end:1.8,text:"Hello"),SubtitleCue(start:1.9,end:2.5,text:"world")]
        let grouped=SubtitleGrouping.group(sample)
        XCTAssertEqual(grouped.count,1)
        XCTAssertEqual(grouped.first?.text,"Hello world")
        XCTAssertTrue(SubtitleWriter.export(grouped,vtt:false).contains("00:00:01,234 --> 00:00:02,500"))
        XCTAssertTrue(SubtitleWriter.export(grouped,vtt:true).hasPrefix("WEBVTT"))
    }
    func testSceneChangeDistance(){
        XCTAssertEqual(MediaEngine.distance([0,0],[255,255]),1)
        XCTAssertEqual(MediaEngine.distance([100,100],[100,100]),0)
    }
    func testWorkspaceKeepsOriginalFile() async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let original=root.appendingPathComponent("original.mp4")
        try Data("fixture only".utf8).write(to:original)
        let workspace=try AnalysisWorkspace.create()
        let copy=try await MediaEngine().importLocal(original,to:workspace)
        XCTAssertTrue(FileManager.default.fileExists(atPath:copy.path))
        XCTAssertNotEqual(copy,original)
        XCTAssertThrowsError(try AnalysisWorkspace.clean(root))
        try AnalysisWorkspace.clean(workspace)
        XCTAssertFalse(FileManager.default.fileExists(atPath:copy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:original.path))
    }
    func testModeratorCannotUseAnalyst() async throws{
        let id="11111111-1111-4111-8111-111111111111"
        let session=Session(access_token:"fixture",refresh_token:"refresh",expires_at:Date().timeIntervalSince1970+3600,expires_in:3600,user:Account(id:id,email:nil))
        let api=Backend(transport:{request in
            XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Bearer fixture")
            let data=request.url!.path=="/auth/v1/user" ? "{\"id\":\"\(id)\"}" : #"[{"role":"moderator","status":"active"}]"#
            return(Data(data.utf8),HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
        },initialSession:session,saveSession:{_ in},clearSession:{})
        do{_=try await api.membership(analystOnly:true);XCTFail("Moderators are not authorized for Analyst")}catch{}
    }
    func testIdentity(){XCTAssertEqual(Bundle.main.bundleIdentifier,"com.devlyon.oaflix.analyst.ios");XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String,"OAFLIX Analyst")}
}
