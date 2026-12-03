import SwiftUI
import OSwindCore

struct CaptureInactivitySettingsView:View {
    @Binding var inactivity:CaptureInactivity
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Picker("When inactive",selection:$inactivity) {
                ForEach(CaptureInactivity.allCases,id:\.self) {Text($0.label).tag($0)}
            }
            Text(inactivity == .pause ? "Desktop capture pauses after two minutes without keyboard, mouse or tablet input. Choose slower checks to keep history while reading or watching without typing.":"After two minutes without input, snapshots and text check at least 30 seconds apart; replay uses 30–45 seconds. Low Power Mode and thermal pressure can slow checks further. Unchanged content is still skipped.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Text("Lock, sleep, permissions and your privacy exclusions always apply. This choice does not keep your Mac awake or start capture.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
