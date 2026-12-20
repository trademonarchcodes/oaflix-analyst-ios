import SwiftUI

struct ResultsView:View{
    @ObservedObject var store:AnalystStore
    @EnvironmentObject private var guide:WalkthroughCoordinator
    @State private var clipStart=0.0
    @State private var clipEnd=0.0
    @State private var preview:PreviewItem?
    @State private var practiceSubtitle=""
    @FocusState private var practiceCaptionFocused:Bool
    private var sceneTarget:String { guide.progress.hasEvidence("scenes-opened") ? "practice.clip-export" : "practice.scene-select" }
    private var captionTarget:String { guide.progress.hasEvidence("subtitle-edited") ? "practice.caption-export" : "practice.caption-edit" }
    private var activeTarget:String? {
        switch guide.current?.id {
        case "analyst.shorts-scenes": return sceneTarget
        case "analyst.subtitles-export": return captionTarget
        default: return guide.current?.id
        }
    }
    var body:some View{
        ScrollViewReader { proxy in
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text("Review results").font(.largeTitle.bold())
                if let result=store.result {
                    overview(result).id("analyst.review")
                        .analystSpotlight("analyst.review",when:guide.complete,title:"Review results",instruction:"The sample result is available for review.")
                    metadata
                    scenePanel(result).id("analyst.shorts-scenes")
                    captionPanel(result).id("analyst.subtitles-export")
                    exportsPanel
                }else{Panel{Image(systemName:"doc.text.magnifyingglass").font(.largeTitle).foregroundStyle(accent);Text("No results yet").font(.title2.bold());Text("Select and analyze a video first.").foregroundStyle(.secondary)}}
            }.padding()
        }.onAppear { if let id=activeTarget { proxy.scrollTo(id,anchor:.center) } }
            .onChange(of:activeTarget) { id in if let id { withAnimation { proxy.scrollTo(id,anchor:.center) } } }
        }.background(canvas).navigationTitle("Results").navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(item:$preview){URLPreview(url:$0.url)}
    }
    func overview(_ result:AnalysisResult)->some View{
        Panel{
            Text(result.media.name).font(.title2.bold()).lineLimit(2)
            LabeledContent("Scene-change candidates",value:String(result.scenes.count))
            LabeledContent("Subtitle cues",value:String(result.cues.count))
            LabeledContent("Duration",value:SubtitleWriter.time(result.media.duration,separator:"."))
            Text("These results require manual review. A visual scene change does not identify a story event or content warning.").font(.caption).foregroundStyle(.secondary)
        }
    }
    var metadata:some View{
        Panel{
            Text("Review metadata").font(.headline)
            field("Synopsis",keyPath:\AnalysisResult.synopsis,lines:4)
            field("Genres / keywords",keyPath:\AnalysisResult.genres,lines:2)
            field("Advisories to review",keyPath:\AnalysisResult.warnings,lines:2)
            field("Review notes",keyPath:\AnalysisResult.note,lines:2)
            Text("No automated content classification or synopsis has been generated. Add verified information yourself.").font(.caption).foregroundStyle(.secondary)
        }
    }
    func field(_ title:String,keyPath:WritableKeyPath<AnalysisResult,String>,lines:Int)->some View{
        VStack(alignment:.leading,spacing:5){
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            TextField(title,text:Binding(get:{store.result?[keyPath:keyPath] ?? ""},set:{value in if var result=store.result{result[keyPath:keyPath]=value;store.result=result}}),axis:.vertical).lineLimit(lines...max(lines,6)).padding(10).background(canvas,in:RoundedRectangle(cornerRadius:9)).disabled(store.busy)
        }
    }
    func scenePanel(_ result:AnalysisResult)->some View{
        Panel{
            Label("Scene / Shorts candidates",systemImage:"scissors").font(.headline)
            if result.scenes.isEmpty{Text("No large sampled frame changes were detected. You can still choose a manual clip.").font(.caption).foregroundStyle(.secondary)}
            if guide.current?.id=="analyst.shorts-scenes" && store.sampleAnalyzed {
                // Both operations use real detected scene intervals and the real native exporter.
                Button(result.scenes.isEmpty ? "Select manual practice interval" : "Select first detected scene") {
                    if let scene=result.scenes.first, scene.end>scene.start {
                        clipStart=scene.start;clipEnd=min(scene.end,result.media.duration)
                    } else {clipStart=0;clipEnd=min(5,result.media.duration)}
                    if clipEnd<=clipStart {clipStart=0;clipEnd=min(5,result.media.duration)}
                    store.acknowledgePracticeScene(start:clipStart,end:clipEnd)
                }.disabled(store.busy)
                    .id("practice.scene-select")
                    .analystSpotlight("analyst.shorts-scenes",when:!guide.progress.hasEvidence("scenes-opened"),title:"Scene selection",instruction:"Select a real detected scene (or the manual interval if no changes were detected).")
                Button("Export practice interval as MP4") {store.createClip(start:clipStart,end:clipEnd)}
                    .disabled(store.busy || clipEnd<=clipStart || clipEnd>result.media.duration)
                    .id("practice.clip-export")
                    .analystSpotlight("analyst.shorts-scenes",when:guide.progress.hasEvidence("scenes-opened"),title:"Export clip",instruction:"Export the selected interval using the local video engine. Continue unlocks after a successful export.")
                if store.busy {ProgressView()}
            }
            ForEach(result.scenes){scene in
                Button{
                    clipStart=scene.start;clipEnd=scene.end
                    store.acknowledgePracticeScene(start:clipStart,end:clipEnd)
                }label:{
                    HStack{Image(systemName:"scissors").foregroundStyle(accent);VStack(alignment:.leading){Text("\(SubtitleWriter.time(scene.start,separator:".")) – \(SubtitleWriter.time(scene.end,separator:"."))").font(.subheadline.bold());Text("Visual change score: \(Int(scene.change*100)) / 100").font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right")}
                }.buttonStyle(.plain).disabled(store.busy)
                Divider()
            }
            Text("Manual trim").font(.subheadline.bold())
            let maxValue=max(0.1,result.media.duration)
            Text("Start: \(SubtitleWriter.time(clipStart,separator:"."))").font(.caption.monospacedDigit())
            Slider(value:$clipStart,in:0...maxValue,onEditingChanged:{ editing in if !editing { store.acknowledgePracticeScene(start:clipStart,end:clipEnd) } }).disabled(store.busy)
            Text("End: \(SubtitleWriter.time(clipEnd,separator:"."))").font(.caption.monospacedDigit())
            Slider(value:$clipEnd,in:0...maxValue,onEditingChanged:{ editing in if !editing { store.acknowledgePracticeScene(start:clipStart,end:clipEnd) } }).disabled(store.busy)
            Button{if let source=store.input{preview=PreviewItem(url:source)}}label:{Label("Review source video",systemImage:"play.circle")}.disabled(store.busy)
            Button{store.createClip(start:clipStart,end:clipEnd)}label:{Label("Export selected interval as MP4",systemImage:"square.and.arrow.up")}.disabled(store.busy || clipEnd<=clipStart || clipEnd>result.media.duration)
            Text("Exports are separate files. This does not crop portrait Shorts or publish any content.").font(.caption).foregroundStyle(.secondary)
        }.onAppear{
            clipStart=0;clipEnd=min(30,result.media.duration)
        }
    }
    func captionPanel(_ result:AnalysisResult)->some View{
        Panel{
            Label("Subtitle draft",systemImage:"captions.bubble").font(.headline)
            if result.cues.isEmpty{Text("No recognized cues yet. Enable local speech recognition during analysis, or add a manual subtitle.").font(.caption).foregroundStyle(.secondary)}
            if guide.current?.id == "analyst.subtitles-export" && store.sampleSelected {
                VStack(alignment:.leading,spacing:10) {
                    TextField("Practice subtitle text", text:$practiceSubtitle)
                        .textFieldStyle(.roundedBorder).focused($practiceCaptionFocused)
                    Button("Add subtitle cue") {
                        if store.addPracticeCue(practiceSubtitle) { practiceCaptionFocused=false;practiceSubtitle="" }
                    }.disabled(store.busy || practiceSubtitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.id("practice.caption-edit")
                    .analystSpotlight("analyst.subtitles-export",when:!guide.progress.hasEvidence("subtitle-edited"),title:"Edit subtitles",instruction:"Type your own caption and add a real subtitle cue.")
                Button("Generate JSON, SRT and VTT exports") { store.exportResults() }
                    .disabled(store.busy || !guide.progress.hasEvidence("subtitle-edited"))
                    .id("practice.caption-export")
                    .analystSpotlight("analyst.subtitles-export",when:guide.progress.hasEvidence("subtitle-edited"),title:"Export subtitles",instruction:"Create the review file and subtitle exports. Continue unlocks after successful writes.")
            } else {
                NavigationLink{CueEditor(store:store)}label:{Label("Edit subtitle cues (\(result.cues.count))",systemImage:"square.and.pencil")}
            }
            ForEach(Array(result.cues.prefix(3).enumerated()),id:\.offset){_,cue in
                VStack(alignment:.leading,spacing:3){Text(SubtitleWriter.time(cue.start,separator:".")).font(.caption.monospacedDigit()).foregroundStyle(accent);Text(cue.text).font(.subheadline)}
            }
        }
    }
    var exportsPanel:some View{
        Panel{
            Text("Review & export").font(.headline)
            if store.busy{ProgressView();Text(store.stage).font(.caption)}
            Button{store.exportResults()}label:{Label("Generate JSON, SRT and VTT exports",systemImage:"doc.badge.plus")}.disabled(store.busy)
            ForEach(store.exports,id:\.self){file in
                VStack(alignment:.leading,spacing:5){
                    Text(file.lastPathComponent).font(.caption).lineLimit(2)
                    HStack{
                        if file.pathExtension=="mp4"{Button{preview=PreviewItem(url:file)}label:{Label("Play clip",systemImage:"play.circle")}}
                        ShareLink(item:file){Label("Save / share",systemImage:"square.and.arrow.up")}
                    }
                };Divider()
            }
            Text("Review accepted outputs and save them to Files or import into Studio manually. Clearing this workspace removes unexported copies.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct CueEditor:View{
    @ObservedObject var store:AnalystStore
    @State private var start="0"
    @State private var end="2"
    @State private var text=""
    @State private var error:String?
    var body:some View{
        List{
            Section("Add manual cue"){
                TextField("Start seconds",text:$start).keyboardType(.decimalPad)
                TextField("End seconds",text:$end).keyboardType(.decimalPad)
                TextField("Subtitle",text:$text,axis:.vertical)
                Button("Add cue"){add()}.disabled(store.busy || text.isEmpty)
                if let error{Text(error).foregroundStyle(.red).font(.caption)}
            }
            Section("Review cues"){
                ForEach(Array((store.result?.cues ?? []).enumerated()),id:\.offset){index,cue in
                    VStack(alignment:.leading,spacing:7){
                        Text("\(SubtitleWriter.time(cue.start,separator:".")) – \(SubtitleWriter.time(cue.end,separator:"."))").font(.caption.monospacedDigit()).foregroundStyle(accent)
                        TextField("Subtitle",text:Binding(get:{if let cues=store.result?.cues,cues.indices.contains(index){return cues[index].text};return ""},set:{value in if var result=store.result,result.cues.indices.contains(index){result.cues[index].text=value;store.result=result}}),axis:.vertical).disabled(store.busy)
                    }
                }.onDelete{offsets in if var result=store.result,!store.busy{result.cues.remove(atOffsets:offsets);store.result=result}}
            }
        }.navigationTitle("Subtitle editor").toolbar{EditButton()}
    }
    func add(){
        guard var result=store.result,let s=Double(start),let e=Double(end),s.isFinite,e.isFinite,s>=0,e>s,e<=result.media.duration else{error="Enter a valid interval within the video.";return}
        result.cues.append(SubtitleCue(start:s,end:e,text:text));result.cues.sort{$0.start<$1.start};store.result=result;text="";error=nil
    }
}
