import Foundation
import HermesKit

/// What the System screens call the Mac and the agent.
///
/// Normally that is whatever the paired Mac goes by. A debug build can show a made-up
/// install instead (`SystemShowcase`), which brings names of its own, so that nothing of
/// the owner's is on a screen that is shown to other people.
enum SystemNames {
    static func mac(_ app: AppModel, fallback: String = "Your Mac") -> String {
        #if DEBUG
        if SystemDebug.isShowcase { return SystemShowcase.macName }
        #endif
        return app.connection?.name ?? fallback
    }

    static func agent(_ app: AppModel) -> String {
        #if DEBUG
        if SystemDebug.isShowcase { return SystemShowcase.agentName }
        #endif
        return app.agentName
    }
}
