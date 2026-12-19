import SwiftUI
import AVKit
import Speech
import UniformTypeIdentifiers

@main struct OAFLIXAnalyst: App {
    @StateObject private var account = AccountStore()
    var body: some Scene {
        WindowGroup {
            CompanionRoot(title:"OAFLIX ANALYST") {
                if account.restoring { ProgressView("Checking account…").frame(maxWidth:.infinity,maxHeight:.infinity).background(canvas) }
                else if let identity=account.identity { AnalystTabs(account:account,identity:identity).id(identity.account.id) }
                else { SignIn(account:account) }
            }.preferredColorScheme(.dark).tint(accent).task{await account.restore()}
        }
    }
}
struct AnalystTabs:View{
    @ObservedObject var account:AccountStore
    @StateObject private var store:AnalystStore
    @State private var selected=0
    init(account:AccountStore,identity:Identity){self.account=account;_store=StateObject(wrappedValue:AnalystStore(api:account.api,identity:identity))}
    var body:some View{
        TabView(selection:$selected){
            NavigationStack{AnalystHome(store:store,selected:$selected)}.tabItem{Label("Home",systemImage:"house.fill")}.tag(0)
            NavigationStack{WorkspaceView(store:store,selected:$selected)}.tabItem{Label("Analysis",systemImage:"waveform.path.ecg")}.tag(1)
            NavigationStack{ResultsView(store:store)}.tabItem{Label("Results",systemImage:"doc.text.magnifyingglass")}.tag(2)
            NavigationStack{ModelsView(store:store)}.tabItem{Label("Models",systemImage:"cpu")}.tag(3)
            NavigationStack{AnalystSettings(store:store,account:account)}.tabItem{Label("Settings",systemImage:"gearshape")}.tag(4)
        }.task{store.recover()}.alert("OAFLIX Analyst",isPresented:Binding(get:{store.error != nil},set:{if !$0{store.error=nil}})){
            Button("OK"){store.error=nil}
        }message:{Text(store.error ?? "")}
    }
}
struct AnalystHome:View{
    @ObservedObject var store:AnalystStore
    @Binding var selected:Int
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                HStack{
                    Image("Brand").resizable().scaledToFit().frame(width:44,height:44)
                    VStack(alignment:.leading,spacing:3){Text("OAFLIX ANALYST").font(.headline.bold());Text("Video preparation workspace").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                }
                VStack(alignment:.leading,spacing:8){
                    Text("Analyze your content").font(.system(size:34,weight:.bold))
                    Text("Inspect, scan, transcribe and trim your video locally before sending anything back to Studio.").font(.subheadline).foregroundStyle(.secondary)
                    Button{selected=1}label:{Label(store.input==nil ? "Start analysis":"Open workspace",systemImage:"play.circle.fill").fontWeight(.bold).frame(maxWidth:.infinity).padding().background(accent,in:RoundedRectangle(cornerRadius:12)).foregroundStyle(.white)}
                }.padding(20).background(LinearGradient(colors:[Color(red:0.07,green:0.13,blue:0.27),surface],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                if let info=store.info{
                    Panel{
                        Label("Current video",systemImage:"film").font(.headline)
                        Text(info.name).fontWeight(.semibold).lineLimit(2)
                        Text("\(info.width) × \(info.height) • \(ByteCountFormatter.string(fromByteCount:info.bytes,countStyle:.file))").font(.caption).foregroundStyle(.secondary)
                        Text(store.stage).font(.caption).foregroundStyle(accent)
                    }
                }
                Panel{Label("Private workspace",systemImage:"lock.shield").font(.headline);Text("Original files are never modified. Only your explicit exports leave the temporary workspace.").foregroundStyle(.secondary).font(.subheadline)}
                Panel{Label("Human review",systemImage:"checkmark.seal").font(.headline);Text("Scene-change candidates and speech drafts are suggestions, not verified content classifications.").foregroundStyle(.secondary).font(.subheadline)}
            }.padding()
        }.background(canvas).navigationTitle("Analyst").navigationBarTitleDisplayMode(.inline)
    }
}
struct WorkspaceView:View {
    @ObservedObject var store:AnalystStore
    @Binding var selected:Int
    @State private var importer=false
    @State private var studio=false
    @State private var speech=false
    @State private var preview:PreviewItem?
    @State private var clearing=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text("Analysis workspace").font(.largeTitle.bold())
                GuidedFeature(id: "video-source", title: "Select your source video", detail: "Choose a local video or an authorized Studio submission. An imported temporary copy leaves the original untouched.", instruction: "Use the highlighted source area and choose a video. Practice completes when a source is loaded.", token: store.info == nil ? nil : store.input?.absoluteString) {
                    if let info=store.info { videoPanel(info) }
                    else { sourcePanel }
                }
                Panel {
                    Label(store.stage,systemImage:store.busy ? "waveform.path.ecg":"checkmark.circle").font(.headline)
                    if store.busy{ProgressView(value:store.progress).tint(accent);Text("\(Int(store.progress*100))%").font(.caption).foregroundStyle(accent);Button("Cancel",role:.destructive){store.cancel()}}
                }
                if store.input != nil{
                    Panel {
                        Text("Processing options").font(.headline)
                        Toggle("Shorts / portrait video",isOn:$store.shorts).disabled(store.busy)
                        GuidedFeature(id: "subtitle-option", title: "Speech recognition", detail: "Enable a local subtitle draft if your device supports it. Speech stays on-device; review the cues before using them.", instruction: "Change the highlighted switch if you want to include or exclude speech processing.", token: String(speech)) {
                            Toggle("Generate local subtitle draft",isOn:$speech).disabled(store.busy)
                        }
                        if speech{
                            TextField("Speech language (e.g. en-US)",text:$store.speechLanguage).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Text("Uses only Apple's available on-device speech engine. No cloud fallback.").font(.caption).foregroundStyle(.secondary)
                        }
                        Button {store.analyze(includeSpeech:speech)}label:{Label("Analyze video",systemImage:"waveform.badge.magnifyingglass").fontWeight(.bold).frame(maxWidth:.infinity).padding().background(accent,in:RoundedRectangle(cornerRadius:10)).foregroundStyle(.white)}.disabled(store.busy)
                        if store.result != nil{Button("Review results"){selected=2}}
                    }
                }
                if store.workspace != nil && !store.busy{
                    Button("Clear temporary workspace",role:.destructive){clearing=true}.padding(8)
                }
            }.padding()
        }.background(canvas).navigationTitle("Analysis").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented:$importer,allowedContentTypes:[.movie],allowsMultipleSelection:false){result in
                switch result{case .success(let urls):if let url=urls.first{store.selectLocal(url)};case .failure(let error):store.error=error.localizedDescription}
            }
            .sheet(isPresented:$studio){NavigationStack{StudioSources(store:store)}}
            .fullScreenCover(item:$preview){URLPreview(url:$0.url)}
            .confirmationDialog("Remove the temporary copy and current results? Original files are kept.",isPresented:$clearing){
                Button("Clear workspace",role:.destructive){store.clear()}
            }
    }
    var sourcePanel:some View{
        Panel{
            Image(systemName:"film.stack").font(.system(size:42)).foregroundStyle(accent)
            Text("Select one video").font(.title3.bold())
            Text("Choose a device video or an authorized Studio submission.").font(.subheadline).foregroundStyle(.secondary)
            Button{importer=true}label:{Label("Choose video",systemImage:"folder").frame(maxWidth:.infinity).padding().background(accent,in:RoundedRectangle(cornerRadius:10)).foregroundStyle(.white)}.disabled(store.busy || store.workspace != nil)
            Button{studio=true}label:{Label("Select from Studio",systemImage:"tray.and.arrow.down")}.disabled(store.busy || store.workspace != nil)
            Button {
                guard let sample = Bundle.main.url(forResource: "oaflix-practice", withExtension: "mp4") ?? Bundle.main.url(forResource: "oaflix-practice", withExtension: "mp4", subdirectory: "Resources") else {
                    store.error = "The bundled practice video is unavailable."
                    return
                }
                store.selectLocal(sample)
            } label: { Label("Practise with sample video", systemImage:"film") }.disabled(store.busy || store.workspace != nil)
        }
    }
    func videoPanel(_ info:VideoInfo)->some View{
        Panel{
            Label(info.name,systemImage:"film").font(.headline).lineLimit(2)
            LabeledContent("Resolution",value:"\(info.width) × \(info.height)")
            LabeledContent("Duration",value:SubtitleWriter.time(info.duration,separator:"."))
            LabeledContent("Size",value:ByteCountFormatter.string(fromByteCount:info.bytes,countStyle:.file))
            LabeledContent("Audio",value:info.hasAudio ? "Detected":"None")
            LabeledContent("Orientation",value:info.landscape ? "Landscape":"Portrait")
            if let input=store.input {Button{preview=PreviewItem(url:input)}label:{Label("Play local video",systemImage:"play.circle.fill")}.disabled(store.busy)}
        }
    }
}
struct StudioSources:View{
    @ObservedObject var store:AnalystStore
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        List{
            if store.sources.isEmpty{Text("No accessible Studio video submissions.").foregroundStyle(.secondary)}
            ForEach(store.sources){row in
                Button{store.selectRemote(row);dismiss()}label:{VStack(alignment:.leading,spacing:5){Text(row.title).font(.headline);Text(row.content_type).font(.caption).foregroundStyle(.secondary)}}
            }
        }.navigationTitle("Studio videos").task{await store.loadSources()}.refreshable{await store.loadSources()}
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Close"){dismiss()}}}
    }
}
struct ModelsView:View{
    @ObservedObject var store:AnalystStore
    @State private var supported=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text("Local engines").font(.largeTitle.bold())
                Panel{
                    Label("Scene-change sampling",systemImage:"film").font(.headline)
                    Text("Included • AVFoundation frame sampling and luminance difference.").foregroundStyle(.secondary).font(.subheadline)
                }
                Panel{
                    Label("Offline speech recognition",systemImage:"waveform").font(.headline)
                    TextField("Language code",text:$store.speechLanguage).textInputAutocapitalization(.never).autocorrectionDisabled().padding(10).background(canvas,in:RoundedRectangle(cornerRadius:8))
                    Text(supported ? "On-device support reported for this language.":"On-device support not reported for this language.").foregroundStyle(supported ? .green:.orange)
                    Button("Check again"){check()}
                    Text("Apple's device-provided model is used only if available. No model downloads or paid services are triggered by OAFLIX.").font(.caption).foregroundStyle(.secondary)
                }
                Panel{Label("Manual metadata & advisories",systemImage:"square.and.pencil").font(.headline);Text("Review and edit the description, genres, advisories and subtitle text. Semantic visual/story models are not included in this build.").font(.subheadline).foregroundStyle(.secondary)}
            }.padding()
        }.background(canvas).navigationTitle("Models").onAppear{check()}.onChange(of:store.speechLanguage){_ in check()}
    }
    func check(){supported=SFSpeechRecognizer(locale:Locale(identifier:store.speechLanguage))?.supportsOnDeviceRecognition ?? false}
}
struct AnalystSettings:View{
    @ObservedObject var store:AnalystStore
    @ObservedObject var account:AccountStore
    @State private var confirming=false
    var body:some View{
        Form{
            Section("Account"){LabeledContent("Email",value:store.identity.account.email ?? "OAFLIX account");LabeledContent("Role",value:store.identity.role.label)}
            Section("Privacy"){
                Text("Videos are processed locally after import. Results are never auto-published.")
                Text("Unexported workspace files are temporary and are cleared when a new session is started. Save accepted exports to Files.")
                if store.busy{Button("Cancel current job",role:.destructive){store.cancel()}}
                else if store.workspace != nil{Button("Clear workspace",role:.destructive){store.clear()}}
            }
            Section("Help Centre") {
                NavigationLink {
                    FeatureHelpCentre(topics: [
                        ("Import a video", "Open Analysis and choose a local file or an authorized Studio submission. Help beside the source area highlights it until a video loads."),
                        ("Processing", "Review resolution, audio and orientation. Choose processing options and run analysis on-device."),
                        ("Local subtitles", "Enable local speech recognition if available and review every cue before export."),
                        ("Results", "Inspect scene candidates, edit metadata and captions, and export the files you explicitly choose."),
                        ("Privacy", "Your original is not modified. Results are never automatically published.")
                    ])
                } label: { Label("Browse feature guides", systemImage: "questionmark.circle") }
            }
            Section("Version"){LabeledContent("Build",value:"1");Link("Studio website",destination:URL(string:"https://oaflixstudio.pages.dev")!)}
            Button("Sign out",role:.destructive){confirming=true}.disabled(store.busy)
        }.navigationTitle("Settings").confirmationDialog("Sign out and clear the temporary workspace?",isPresented:$confirming){
            Button("Sign out",role:.destructive){Task{await store.signOut(account:account)}}
        }
    }
}
