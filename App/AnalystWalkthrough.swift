import SwiftUI

enum AnalystWalkthrough {
    /// The current stable step is authoritative; a temporary sample can be
    /// reconstructed without crediting completed actions twice or skipping ahead.
    static func destination(step: String?, completed: Bool, sampleAnalyzed: Bool) -> Int? {
        switch step {
        case nil: return nil
        case "analyst.dashboard": return completed ? 1 : 0
        case "analyst.review": return completed && sampleAnalyzed ? 2 : 1
        case "analyst.shorts-scenes", "analyst.subtitles-export": return sampleAnalyzed ? 2 : 1
        default: return 1
        }
    }

    static let steps = [
        WalkthroughStep("analyst.dashboard", "workspace-opened"),
        WalkthroughStep("analyst.sample", "sample-ready"),
        WalkthroughStep("analyst.prepare", "validation-reviewed"),
        WalkthroughStep("analyst.analyze", "analysis-started"),
        WalkthroughStep("analyst.progress", "analysis-completed"),
        WalkthroughStep("analyst.review", "review-opened"),
        WalkthroughStep("analyst.shorts-scenes", "scenes-opened", "short-exported"),
        WalkthroughStep("analyst.subtitles-export", "subtitle-edited", "result-exported")
    ]
}
private struct AnalystHighlight: ViewModifier {
    @EnvironmentObject var guide: WalkthroughCoordinator
    @State private var appeared=false
    let step: String
    let visible: Bool
    let title: String
    let instruction: String
    func body(content: Content) -> some View {
        content.background {
            SpotlightAnchor(active: appeared && visible && guide.current?.id == step,
                            completed: guide.complete,
                            title: "\(guide.number) of \(guide.total) · \(title)",
                            instruction: instruction, mandatory: true, close: { guide.advance() })
        }.onAppear{appeared=true}.onDisappear{appeared=false}
    }
}
extension View {
    func analystSpotlight(_ step: String, when visible: Bool = true, title: String, instruction: String) -> some View {
        modifier(AnalystHighlight(step: step, visible: visible, title: title, instruction: instruction))
    }
}
