import SwiftUI
import WidgetKit

struct UyanikEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct UyanikProvider: TimelineProvider {
    private func current() -> WidgetSnapshot {
        let defaults = UserDefaults(suiteName: Shared.appBundleID)
        AppLanguage.load(from: defaults)
        return WidgetSnapshot.read(defaults: defaults)
    }

    func placeholder(in context: Context) -> UyanikEntry {
        UyanikEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (UyanikEntry) -> Void) {
        completion(UyanikEntry(date: Date(), snapshot: current()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UyanikEntry>) -> Void) {
        let now = Date()
        // Pil yüzdesi için çeyrek saatte bir tazelenir; ayar değişince uygulama widget'ı hemen yeniler.
        completion(Timeline(entries: [UyanikEntry(date: now, snapshot: current())],
                            policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

struct UyanikWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    var body: some View {
        Group {
            if family == .systemMedium {
                UyanikMediumView(snapshot: snapshot)
            } else {
                UyanikSmallView(snapshot: snapshot)
            }
        }
        .localizedLayout()
        .containerBackground(for: .widget) {
            UyanikWidgetBackground(awake: snapshot.awake)
        }
        .widgetURL(WidgetLink.url(for: .showWindow, token: nil))
    }
}

struct UyanikWidget: Widget {
    init() { AppLanguage.load(from: UserDefaults(suiteName: Shared.appBundleID)) }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Shared.widgetKind, provider: UyanikProvider()) { entry in
            UyanikWidgetView(snapshot: entry.snapshot)
        }
        .configurationDisplayName("MDeck")
        .description(t("Shows whether your Mac stays awake with the lid closed. The medium size has two switches."))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct UyanikWidgetBundle: WidgetBundle {
    var body: some Widget {
        UyanikWidget()
    }
}
