import SwiftUI
import AVKit
import Speech

struct AnalystSubmission:Decodable,Identifiable{
    let id:String;let title:String;let publisher_id:String;let video_path:String?
    let content_type:String
}
extension Backend {
    func analystSources(_ identity:Identity) async throws->[AnalystSubmission]{
        let filter=identity.role == .creator ? "&publisher_id=eq.\(identity.account.id)":""
        return try await authorizedRequest("/rest/v1/movie_submissions?select=id,title,publisher_id,video_path,content_type&video_path=not.is.null&archived_at=is.null&order=created_at.desc&limit=100"+filter,identity:identity,allowed:[.creator,.superAdmin])
    }
}
@MainActor final class AnalystStore:ObservableObject{
    let api:Backend
    let identity:Identity
    let engine=MediaEngine()
    let guide: WalkthroughCoordinator
    @Published private(set) var sampleSelected = false
    @Published private(set) var sampleAnalyzed = false
    @Published var sources:[AnalystSubmission]=[]
    @Published var workspace:URL?
    @Published var input:URL?
    @Published var info:VideoInfo?
    @Published var result:AnalysisResult?
    @Published var busy=false
    @Published var stage="Ready"
    @Published var progress=0.0
    @Published var error:String?
    @Published var exports:[URL]=[]
    @Published var shorts=false
    @Published var speechLanguage="en-US"
    private var operation:Task<Void,Never>?
    init(api:Backend,identity:Identity,walkthroughDefaults:UserDefaults = .standard){
        self.api=api;self.identity=identity
        guide=WalkthroughCoordinator(account: identity.account.id, role: "analyst." + identity.role.rawValue, steps: AnalystWalkthrough.steps, skippable: false, defaults:walkthroughDefaults)
    }
    func selectPracticeSample() {
        guard !busy, workspace == nil else { return }
        guard let url = Bundle.main.url(forResource: "oaflix-practice", withExtension: "mp4") ?? Bundle.main.url(forResource: "oaflix-practice", withExtension: "mp4", subdirectory: "Resources") else {
            error = "The bundled practice video is unavailable. Please install the latest app update."
            return
        }
        selectLocal(url, practice: true)
    }
    /// These are called by the real workspace controls (and the integration test).
    func confirmPracticeDetails() {
        guard sampleSelected, info != nil, !busy else {return}
        guide.record("validation-reviewed", step:"analyst.prepare")
    }
    func reviewPracticeResults() {
        guard sampleSelected, sampleAnalyzed, result != nil else {return}
        guide.record("review-opened",step:"analyst.review")
    }
    func acknowledgePracticeScene(start:Double,end:Double) {
        guard sampleSelected, sampleAnalyzed, let info, start >= 0, end > start, end <= info.duration else {return}
        guide.record("scenes-opened",step:"analyst.shorts-scenes")
    }
    @discardableResult func addPracticeCue(_ text:String)->Bool {
        let caption=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy, sampleSelected, sampleAnalyzed, !caption.isEmpty, var updated=result,
              updated.media.duration > 0, guide.current?.id=="analyst.subtitles-export" else {return false}
        updated.cues.append(SubtitleCue(start:0,end:min(2,updated.media.duration),text:caption))
        updated.cues.sort{$0.start<$1.start}
        result=updated
        guide.record("subtitle-edited",step:"analyst.subtitles-export")
        return true
    }
    func recover(){
        do{try AnalysisWorkspace.recover()}catch{self.error=error.localizedDescription;stage="Cleanup required"}
    }
    func loadSources() async{
        do{sources=try await api.analystSources(identity)}catch{self.error=error.localizedDescription}
    }
    func selectLocal(_ url:URL, practice:Bool = false){
        let filename=url.lastPathComponent
        beginImport(name:filename, practice:practice){engine,folder in try await engine.importLocal(url,to:folder)}
    }
    func selectRemote(_ row:AnalystSubmission){
        guard let path=row.video_path else{return}
        let api=self.api,identity=self.identity
        beginImport(name:row.title){engine,folder in
            let remote=try await api.media(path,identity:identity)
            return try await engine.importRemote(remote,to:folder)
        }
    }
    private func beginImport(name:String,practice:Bool = false,transfer:@escaping @Sendable(MediaEngine,URL)async throws->URL){
        guard !busy,workspace==nil else{error="Clear the current workspace before selecting another video.";return}
        do{
            try AnalysisWorkspace.recover()
            let folder=try AnalysisWorkspace.create();workspace=folder
            busy=true;stage="Preparing private video copy";progress=0;error=nil
            operation=Task{
                defer{busy=false;operation=nil}
                do{
                    let file=try await transfer(engine,folder)
                    try Task.checkCancellation()
                    let inspected=try await engine.inspect(file,name:name)
                    try Task.checkCancellation()
                    input=file;info=inspected;shorts = !inspected.landscape
                    sampleSelected=practice;sampleAnalyzed=false
                    if practice { guide.record("sample-ready", step: "analyst.sample") }
                    stage="Ready to analyze";progress=1
                }catch{
                    let cancellation=Task.isCancelled
                    do{try AnalysisWorkspace.clean(folder);workspace=nil}catch{self.error=error.localizedDescription;stage="Cleanup required";return}
                    input=nil;info=nil;stage=cancellation ? "Cancelled":"Import failed"
                    if !cancellation{self.error=error.localizedDescription}
                }
            }
        }catch{self.error=error.localizedDescription}
    }
    func analyze(includeSpeech:Bool){
        guard !busy,let input,let info,let workspace else{return}
        guard shorts || info.landscape else{error="Portrait video must be marked as Shorts.";return}
        busy=true;stage="Scanning scene changes";progress=0;error=nil
        if sampleSelected { guide.record("analysis-started", step: "analyst.analyze") }
        let language=speechLanguage
        operation=Task{
            defer{busy=false;operation=nil}
            do{
                let scenes=try await engine.sceneScan(input,info:info,report:{value in Task{@MainActor in self.progress=value}})
                try Task.checkCancellation()
                var output=AnalysisResult(media:info,scenes:scenes,cues:[])
                if let previous=result {output.synopsis=previous.synopsis;output.genres=previous.genres;output.warnings=previous.warnings;output.note=previous.note;output.cues=previous.cues}
                result=output
                if includeSpeech && info.hasAudio{
                    stage="Offline speech recognition";progress=0
                    do{
                        let cues=try await engine.transcribe(input,workspace:workspace,info:info,language:language,report:{value in Task{@MainActor in self.progress=value}})
                        try Task.checkCancellation()
                        output.cues=SubtitleGrouping.group(cues);result=output
                        stage="Review results"
                    }catch is CancellationError{throw CancellationError()}
                    catch{self.error="Scene scan saved. Subtitles unavailable: "+error.localizedDescription;stage="Review results"}
                }else{stage="Review results"}
                progress=1
                if sampleSelected { sampleAnalyzed=true; guide.record("analysis-completed", step: "analyst.progress") }
            }catch{
                stage=Task.isCancelled ? "Cancelled":"Analysis interrupted"
                if !Task.isCancelled{self.error=error.localizedDescription}
            }
        }
    }
    func cancel(){operation?.cancel();stage="Cancelling…"}
    func clear() {
        guard !busy,let workspace else{return}
        do{try AnalysisWorkspace.clean(workspace);self.workspace=nil;input=nil;info=nil;result=nil;exports=[];sampleSelected=false;sampleAnalyzed=false;stage="Ready";progress=0;error=nil}
        catch{self.error=error.localizedDescription;stage="Cleanup required"}
    }
    func createClip(start:Double,end:Double){
        guard !busy,let input,let info,let workspace else{return}
        busy=true;stage="Exporting local clip";progress=0;error=nil
        operation=Task{
            defer{busy=false;operation=nil}
            do{let url=try await engine.exportClip(input,workspace:workspace,start:start,end:end,duration:info.duration);exports.append(url);stage="Clip ready";progress=1
                if sampleSelected { guide.record("short-exported", step: "analyst.shorts-scenes") }}
            catch{stage=Task.isCancelled ? "Cancelled":"Export failed";if !Task.isCancelled{self.error=error.localizedDescription}}
        }
    }
    func exportResults(){
        guard !busy,let workspace,let result else{return}
        do{
            let id=UUID().uuidString.prefix(8)
            let json=workspace.appendingPathComponent("OAFLIX-review-\(id).json")
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(result).write(to:json,options:.atomic)
            exports.append(json)
            if !result.cues.isEmpty {
                for vtt in [false,true]{
                    let file=workspace.appendingPathComponent("OAFLIX-subtitles-\(id).\(vtt ? "vtt":"srt")")
                    try SubtitleWriter.export(result.cues,vtt:vtt).write(to:file,atomically:true,encoding:.utf8);exports.append(file)
                }
            }
            stage="Exports ready for manual review"
            if sampleSelected && !result.cues.isEmpty { guide.record("result-exported", step: "analyst.subtitles-export") }
        }catch{self.error=error.localizedDescription}
    }
    func signOut(account:AccountStore) async{
        guard !busy else{return}
        clear()
        guard workspace==nil else{return}
        await account.signOut()
    }
}
enum SubtitleGrouping {
    static func group(_ words:[SubtitleCue])->[SubtitleCue]{
        var result:[SubtitleCue]=[]
        for word in words.sorted(by:{$0.start<$1.start}) where word.end>word.start && !word.text.isEmpty{
            if let last=result.last,word.start-last.end<1.1,word.end-last.start<=5,last.text.count+word.text.count<74{
                result[result.count-1]=SubtitleCue(start:last.start,end:max(last.end,word.end),text:last.text+" "+word.text)
            }else{result.append(word)}
        }
        return result
    }
}
