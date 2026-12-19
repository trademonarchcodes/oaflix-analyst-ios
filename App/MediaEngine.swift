import Foundation
import AVFoundation
import CoreGraphics
import Speech

struct VideoInfo: Codable, Equatable {
    let name: String
    let duration: Double
    let width: Int
    let height: Int
    let bytes: Int64
    let hasAudio: Bool
    var landscape: Bool { width >= height }
}
struct SceneCandidate: Codable, Identifiable, Equatable {
    let start: Double
    let end: Double
    let change: Double
    var id: Double { start }
}
struct SubtitleCue: Codable, Identifiable, Equatable {
    let start: Double
    let end: Double
    var text: String
    var id: Double { start }
}
struct AnalysisResult: Codable {
    let media: VideoInfo
    let scenes: [SceneCandidate]
    var cues: [SubtitleCue]
    var synopsis = ""
    var genres = ""
    var warnings = ""
    var note = ""
}
enum SubtitleWriter {
    static func time(_ seconds: Double, separator: String) -> String {
        let ms = Int((max(0,seconds) * 1000).rounded())
        return String(format:"%02d:%02d:%02d%@%03d",ms/3600000,(ms/60000)%60,(ms/1000)%60,separator,ms%1000)
    }
    static func export(_ cues:[SubtitleCue],vtt:Bool)->String{
        let rows=cues.filter{$0.start.isFinite && $0.end.isFinite && $0.end>$0.start && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.sorted{$0.start<$1.start}
        let body=rows.enumerated().map{index,cue in
            let timing="\(time(cue.start,separator:vtt ? ".":",")) --> \(time(cue.end,separator:vtt ? ".":","))"
            return (vtt ? "" : "\(index+1)\n")+timing+"\n"+cue.text.trimmingCharacters(in:.whitespacesAndNewlines)
        }.joined(separator:"\n\n")
        return (vtt ? "WEBVTT\n\n":"")+body+"\n"
    }
}
enum AnalysisWorkspace {
    static let root=FileManager.default.temporaryDirectory.appendingPathComponent("OAFLIX-Analyst-Workspaces",isDirectory:true)
    static func recover() throws {
        if FileManager.default.fileExists(atPath:root.path) {
            let items=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil)
            for item in items where UUID(uuidString:item.lastPathComponent) != nil { try FileManager.default.removeItem(at:item) }
        }
    }
    static func create() throws -> URL{
        let url=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.completeUntilFirstUserAuthentication])
        var protected=url;var values=URLResourceValues();values.isExcludedFromBackup=true;try protected.setResourceValues(values)
        return url
    }
    static func clean(_ url:URL) throws{
        guard url.deletingLastPathComponent().standardizedFileURL.path==root.standardizedFileURL.path,UUID(uuidString:url.lastPathComponent) != nil else {throw CompanionError.invalid("Refusing to remove a file outside the analysis workspace.")}
        if FileManager.default.fileExists(atPath:url.path){try FileManager.default.removeItem(at:url)}
        guard !FileManager.default.fileExists(atPath:url.path) else{throw CompanionError.transfer("Temporary workspace cleanup could not be verified.")}
    }
}
actor MediaEngine {
    private let download: @Sendable (URL) async throws -> (URL, URLResponse)
    init(download: @escaping @Sendable (URL) async throws -> (URL, URLResponse) = { try await URLSession.shared.download(from:$0) }) { self.download=download }
    func importLocal(_ source:URL,to workspace:URL) throws -> URL{
        let accessed=source.startAccessingSecurityScopedResource()
        defer{if accessed{source.stopAccessingSecurityScopedResource()}}
        let ext=source.pathExtension.lowercased()
        guard ["mp4","mov","m4v"].contains(ext) else{throw CompanionError.invalid("Choose an MP4, MOV or M4V video.")}
        let dest=workspace.appendingPathComponent("input."+ext)
        guard !FileManager.default.fileExists(atPath:dest.path) else{throw CompanionError.invalid("A source is already in this workspace.")}
        try FileManager.default.copyItem(at:source,to:dest)
        return dest
    }
    func importRemote(_ remote:URL,to workspace:URL) async throws -> URL{
        let (file,response)=try await download(remote)
        defer{try? FileManager.default.removeItem(at:file)}
        try Task.checkCancellation()
        guard let status=(response as? HTTPURLResponse)?.statusCode,(200..<300).contains(status) else{throw CompanionError.transfer("Private video download failed.")}
        let ext=remote.pathExtension.lowercased()
        let dest=workspace.appendingPathComponent("input."+((["mp4","mov","m4v"].contains(ext)) ? ext:"mp4"))
        try FileManager.default.moveItem(at:file,to:dest)
        return dest
    }
    func inspect(_ url:URL,name:String) async throws -> VideoInfo{
        let asset=AVURLAsset(url:url)
        let duration=(try await asset.load(.duration)).seconds
        let tracks=try await asset.loadTracks(withMediaType:.video)
        guard duration.isFinite,duration>0,let track=tracks.first,try await asset.load(.isPlayable) else{throw CompanionError.invalid("This downloaded or selected video is not playable on iOS.")}
        let natural=try await track.load(.naturalSize)
        let transform=try await track.load(.preferredTransform)
        let size=natural.applying(transform)
        let bytes=(try url.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? 0
        let audio=try await asset.loadTracks(withMediaType:.audio)
        return VideoInfo(name:name,duration:duration,width:Int(abs(size.width)),height:Int(abs(size.height)),bytes:Int64(bytes),hasAudio:!audio.isEmpty)
    }
    func sceneScan(_ url:URL,info:VideoInfo,report:@escaping @Sendable(Double)->Void) async throws->[SceneCandidate]{
        let asset=AVURLAsset(url:url)
        let generator=AVAssetImageGenerator(asset:asset)
        generator.appliesPreferredTrackTransform=true
        generator.maximumSize=CGSize(width:64,height:64)
        generator.requestedTimeToleranceBefore=CMTime(seconds:0.25,preferredTimescale:600)
        generator.requestedTimeToleranceAfter=CMTime(seconds:0.25,preferredTimescale:600)
        let count=max(2,min(180,Int(ceil(info.duration/2))))
        var previous:[UInt8]?
        var results:[SceneCandidate]=[]
        var successful=0
        for i in 0..<count{
            try Task.checkCancellation()
            let t=min(max(0,info.duration-0.1),Double(i)*info.duration/Double(count))
            if let image=try? generator.copyCGImage(at:CMTime(seconds:t,preferredTimescale:600),actualTime:nil),let signature=Self.signature(image){
                successful+=1
                if let previous{
                    let score=Self.distance(previous,signature)
                    if score>=0.19{
                        let start=max(0,t-2);let end=min(info.duration,start+30)
                        if end-start>=1 {results.append(SceneCandidate(start:start,end:end,change:score))}
                    }
                }
                previous=signature
            }
            report(Double(i+1)/Double(count))
        }
        guard successful>0 else{throw CompanionError.invalid("Could not decode video frames for analysis.")}
        return Array(results.sorted{$0.change>$1.change}.prefix(12)).sorted{$0.start<$1.start}
    }
    static func distance(_ a:[UInt8],_ b:[UInt8])->Double{
        guard a.count==b.count,!a.isEmpty else{return 0}
        return Double(zip(a,b).reduce(0){$0+abs(Int($1.0)-Int($1.1))})/Double(a.count*255)
    }
    private static func signature(_ image:CGImage)->[UInt8]?{
        let width=32,height=18
        var bytes=[UInt8](repeating:0,count:width*height)
        let valid=bytes.withUnsafeMutableBytes{raw -> Bool in
            guard let base=raw.baseAddress,let ctx=CGContext(data:base,width:width,height:height,bitsPerComponent:8,bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return false}
            ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:height));return true
        }
        return valid ? bytes:nil
    }
    func exportClip(_ input:URL,workspace:URL,start:Double,end:Double,duration:Double) async throws->URL{
        guard start.isFinite,end.isFinite,start>=0,end>start,end<=duration+0.01 else{throw CompanionError.invalid("Choose a valid clip interval.")}
        let output=workspace.appendingPathComponent("OAFLIX-clip-\(UUID().uuidString).mp4")
        let asset=AVURLAsset(url:input)
        guard let exporter=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetHighestQuality),exporter.supportedFileTypes.contains(.mp4) else{throw CompanionError.invalid("This source cannot be exported as MP4 on this device.")}
        exporter.outputURL=output;exporter.outputFileType = .mp4
        exporter.timeRange=CMTimeRange(start:CMTime(seconds:start,preferredTimescale:600),end:CMTime(seconds:end,preferredTimescale:600))
        exporter.shouldOptimizeForNetworkUse=true
        do{try await Self.runExport(exporter);return output}catch{try? FileManager.default.removeItem(at:output);throw error}
    }
    func transcribe(_ input:URL,workspace:URL,info:VideoInfo,language:String,report:@escaping @Sendable(Double)->Void) async throws->[SubtitleCue]{
        guard info.hasAudio else{throw CompanionError.invalid("No audio track was found.")}
        guard await LocalSpeech.authorize() else{throw CompanionError.invalid("Speech recognition permission is required.")}
        guard let recognizer=SFSpeechRecognizer(locale:Locale(identifier:language)),recognizer.supportsOnDeviceRecognition else{throw CompanionError.invalid("Offline speech recognition is unavailable for this device/language. No cloud recognition will be used.")}
        let asset=AVURLAsset(url:input)
        let chunk=45.0
        var offset=0.0
        var cues:[SubtitleCue]=[]
        while offset<info.duration{
            try Task.checkCancellation()
            let end=min(info.duration,offset+chunk)
            let file=workspace.appendingPathComponent("speech-\(UUID().uuidString).m4a")
            do{
                defer{try? FileManager.default.removeItem(at:file)}
                guard let exporter=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetAppleM4A) else{throw CompanionError.invalid("Audio extraction is unavailable for this source.")}
                exporter.outputURL=file;exporter.outputFileType = .m4a
                exporter.timeRange=CMTimeRange(start:CMTime(seconds:offset,preferredTimescale:600),end:CMTime(seconds:end,preferredTimescale:600))
                try await Self.runExport(exporter)
                let segments=try await LocalSpeech.recognize(recognizer,file:file)
                for cue in segments{
                    let start=offset+cue.start,stop=min(end,offset+cue.end)
                    if stop>start{cues.append(SubtitleCue(start:start,end:stop,text:cue.text))}
                }
            }
            offset=end;report(offset/info.duration)
        }
        return cues
    }
    private static func runExport(_ exporter:AVAssetExportSession) async throws{
        try await withTaskCancellationHandler(operation:{
            try Task.checkCancellation()
            await withCheckedContinuation{(continuation:CheckedContinuation<Void,Never>) in exporter.exportAsynchronously{continuation.resume()} }
            try Task.checkCancellation()
            guard exporter.status == .completed else{throw exporter.error ?? CompanionError.transfer("Video export failed.")}
        },onCancel:{exporter.cancelExport()})
    }
}

private final class LocalSpeech: @unchecked Sendable {
    private let lock=NSLock()
    private var task:SFSpeechRecognitionTask?
    private var continuation:CheckedContinuation<[SubtitleCue],Error>?
    private var closed=false
    static func authorize() async -> Bool{
        await withCheckedContinuation{continuation in SFSpeechRecognizer.requestAuthorization{continuation.resume(returning:$0 == .authorized)}}
    }
    static func recognize(_ recognizer:SFSpeechRecognizer,file:URL) async throws->[SubtitleCue]{
        let operation=LocalSpeech()
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation{continuation in operation.begin(recognizer,file:file,continuation:continuation)}
        },onCancel:{operation.finish(.failure(CancellationError()))})
    }
    private func begin(_ recognizer:SFSpeechRecognizer,file:URL,continuation:CheckedContinuation<[SubtitleCue],Error>){
        lock.lock()
        if closed{lock.unlock();continuation.resume(throwing:CancellationError());return}
        self.continuation=continuation;lock.unlock()
        let request=SFSpeechURLRecognitionRequest(url:file)
        request.requiresOnDeviceRecognition=true
        request.shouldReportPartialResults=false
        let newTask=recognizer.recognitionTask(with:request){[weak self] result,error in
            if let result,result.isFinal{
                let cues=result.bestTranscription.segments.map{SubtitleCue(start:$0.timestamp,end:$0.timestamp+max(0.1,$0.duration),text:$0.substring)}
                self?.finish(.success(cues))
            }else if let error{self?.finish(.failure(error))}
        }
        lock.lock()
        if closed{lock.unlock();newTask.cancel()}else{task=newTask;lock.unlock()}
        DispatchQueue.global().asyncAfter(deadline:.now()+100){[weak self] in self?.finish(.failure(CompanionError.transfer("On-device speech recognition timed out. Retry or use manual subtitles.")))}
    }
    private func finish(_ result:Result<[SubtitleCue],Error>){
        lock.lock()
        guard !closed else{lock.unlock();return}
        closed=true;let next=continuation;continuation=nil;let current=task;task=nil;lock.unlock()
        current?.cancel();next?.resume(with:result)
    }
}
