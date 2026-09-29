import SwiftUI
import WidgetKit

@main
struct ScrawlWidgetBundle: WidgetBundle {
    var body: some Widget {
        ScrawlLiveActivity()
        ArmMicControl()
    }
}
