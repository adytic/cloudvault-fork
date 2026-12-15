import ActivityKit
import WidgetKit
import SwiftUI

@main
struct BackupWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BackupAttributes.self) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("CloudVault", systemImage: "icloud.and.arrow.up.fill")
                        .font(.headline)
                    Spacer()
                    Text(context.isStale ? "Menunggu" : "\(context.state.percent)%")
                        .font(.headline.monospacedDigit())
                }
                ProgressView(value: Double(context.state.percent), total: 100)
                    .tint(.cyan)
                HStack {
                    Text(context.isStale ? "Menunggu pembaruan" : context.state.status)
                    Spacer()
                    Text("\(context.state.completed)/\(context.state.total) selesai")
                        .monospacedDigit()
                }
                .font(.caption)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.04, green: 0.09, blue: 0.16))
            .foregroundStyle(.white)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Cadangan", systemImage: "icloud.and.arrow.up.fill").foregroundStyle(.cyan)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.percent)%").font(.headline.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(context.state.percent), total: 100).tint(.cyan)
                        HStack {
                            Text(context.isStale ? "Menunggu pembaruan" : context.state.status)
                            Spacer()
                            Text("\(context.state.completed)/\(context.state.total) selesai")
                        }.font(.caption)
                    }.padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: context.isStale ? "clock" : "icloud.and.arrow.up.fill").foregroundStyle(.cyan)
            } compactTrailing: {
                Text("\(context.state.percent)%").font(.caption.monospacedDigit()).foregroundStyle(.cyan)
            } minimal: {
                ProgressView(value: Double(context.state.percent), total: 100)
                    .progressViewStyle(.circular).tint(.cyan)
            }
            .keylineTint(.cyan)
        }
    }
}
