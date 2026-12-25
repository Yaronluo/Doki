import WidgetKit
import SwiftUI

@main
struct DokiWidgetBundle: WidgetBundle {
    var body: some Widget {
        DokiContinueWidget()
        DokiAiringWidget()
    }
}
