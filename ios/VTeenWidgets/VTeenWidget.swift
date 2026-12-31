import WidgetKit
import SwiftUI

struct VTeenEntry: TimelineEntry {
    let date: Date
}

struct VTeenProvider: TimelineProvider {
    func placeholder(in context: Context) -> VTeenEntry { VTeenEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (VTeenEntry) -> Void) {
        completion(VTeenEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VTeenEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .hour, value: 6, to: Date()) ?? Date()
        completion(Timeline(entries: [VTeenEntry(date: Date())], policy: .after(next)))
    }
}

private enum Brand {
    static let deep = Color(red: 0.05, green: 0.05, blue: 0.08)
    static let violet = Color(red: 0.42, green: 0.36, blue: 1.0)
    static let magenta = Color(red: 1.0, green: 0.25, blue: 0.72)

    static var gradient: LinearGradient {
        LinearGradient(colors: [violet, magenta], startPoint: .leading, endPoint: .trailing)
    }
}

/// `tracking(_:)` is only available starting on iOS 16.0.
private struct OptionalTracking: ViewModifier {
    let amount: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.tracking(amount)
        } else {
            content
        }
    }
}

/// iOS 17 moved widget backgrounds to `containerBackground`; older systems still need an explicit one.
private struct WidgetBackground: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { Brand.deep }
        } else {
            content.background(Brand.deep)
        }
    }
}

struct VTeenWidgetView: View {
    var entry: VTeenEntry

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Brand.deep, Color(red: 0.12, green: 0.08, blue: 0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("VTEEN")
                    .font(.system(size: 22, weight: .black, design: .rounded))
                    .foregroundStyle(.white)

                Text("KHO PHIM TRỰC TUYẾN")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(Brand.violet)
                    .modifier(OptionalTracking(amount: 1.4))

                Spacer(minLength: 0)

                Link(destination: URL(string: "vteen://open")!) {
                    Text("Mở phim")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Brand.gradient))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .modifier(WidgetBackground())
    }
}

@main
struct VTeenWidgets: Widget {
    let kind = "VTeenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VTeenProvider()) { entry in
            VTeenWidgetView(entry: entry)
        }
        .configurationDisplayName("VTEEN")
        .description("Mở nhanh VTEEN từ màn hình chính.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
