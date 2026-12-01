import DAWCore
import SwiftUI

#Preview("메인 창 — 데모") {
    RootView(store: ProjectStore(project: SampleProjects.demo()), engine: SilentEngine())
        .frame(width: 1280, height: 800)
}

#Preview("메인 창 — 라이트") {
    RootView(store: ProjectStore(project: SampleProjects.demo()), engine: SilentEngine())
        .frame(width: 1280, height: 800)
        .preferredColorScheme(.light)
}

#Preview("어레인지 — 64트랙 × 2,000리전") {
    ArrangeView(store: ProjectStore(project: SampleProjects.stress()), engine: SilentEngine(), ui: ArrangeViewState())
        .frame(width: 1200, height: 700)
}

#Preview("빈 프로젝트") {
    RootView(store: ProjectStore(), engine: SilentEngine())
        .frame(width: 1100, height: 700)
}
