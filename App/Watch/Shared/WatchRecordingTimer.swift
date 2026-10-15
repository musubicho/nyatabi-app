import SwiftUI

struct WatchRecordingTimer: View {
    var state: WatchRecordingState

    var body: some View {
        Text(timerInterval: state.timerStart...Date.distantFuture, pauseTime: state.timerPause, countsDown: false)
            .monospacedDigit()
    }
}
