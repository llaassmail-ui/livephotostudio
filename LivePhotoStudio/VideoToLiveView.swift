import SwiftUI

@MainActor
struct VideoToLiveView: View {
    let videoURL: URL
    var body: some View { StudioEditorView(videoURL: videoURL, title: "视频转实况照片") }
}
