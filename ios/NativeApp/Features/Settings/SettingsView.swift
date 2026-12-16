import SwiftUI

enum ClientStyle {
    static let ember = Color(red: 0.66, green: 0.23, blue: 0.04)
    static let apricot = Color(red: 1, green: 0.65, blue: 0.38)
    static let rails: [Color] = [.orange, .teal, .indigo, .pink, .mint]
    static let motion: Animation = .easeInOut(duration: 0.2)

    @MainActor static func tap() {
        guard UserDefaults.standard.object(forKey: "native.haptics") as? Bool ?? true else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

struct ReadingOptions: DynamicProperty {
    @AppStorage("reader.paper") var paper = "Automatic"
    @AppStorage("reader.font") var font = "System"
    @AppStorage("reader.size") var size = 18
    @AppStorage("reader.spacing") var spacing = 155
    @AppStorage("reader.width") var width = 680
    @AppStorage("reader.resume") var resume = true

    func palette(dark: Bool) -> (background: String, ink: String, link: String) {
        switch paper {
        case "Sepia": return ("#FAEED8", "#372C20", "#943200")
        case "Midnight": return ("#141E31", "#E3EBFA", "#FFAC73")
        case "Black": return ("#000000", "#EEEEEE", "#FFAC73")
        default: return dark ? ("#18181A", "#F4F4F5", "#FFAC73") : ("#FFFFFF", "#202126", "#A53700")
        }
    }

    var family: String {
        switch font {
        case "Serif": return "Georgia, serif"
        case "Rounded": return "ui-rounded, -apple-system, sans-serif"
        default: return "-apple-system, sans-serif"
        }
    }
}

struct ReadingSettings: View {
    private var options = ReadingOptions()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = options.palette(dark: scheme == .dark)
        Form {
            Section {
                Text("A quiet moment to read.\nFollow an idea wherever it leads.")
                    .font(.system(size: CGFloat(options.size), design: options.font == "Serif" ? .serif : options.font == "Rounded" ? .rounded : .default))
                    .lineSpacing(CGFloat(options.spacing - 120) / 5)
                    .foregroundColor(Color(hexRGB: colors.ink))
                    .padding(.vertical, 14)
            }.listRowBackground(Color(hexRGB: colors.background))
            Section("Page") {
                Picker("Paper", selection: options.$paper) {
                    ForEach(["Automatic", "Sepia", "Midnight", "Black"], id: \.self) { Text($0).tag($0) }
                }
                Picker("Typeface", selection: options.$font) {
                    ForEach(["System", "Serif", "Rounded"], id: \.self) { Text($0).tag($0) }
                }
                Stepper("Size · \(options.size) pt", value: options.$size, in: 14...32)
                Stepper("Line height · \(options.spacing)%", value: options.$spacing, in: 125...200, step: 5)
                Picker("Maximum width", selection: options.$width) {
                    Text("Narrow").tag(540)
                    Text("Standard").tag(680)
                    Text("Wide").tag(860)
                }
            }
            Toggle("Resume where I left off", isOn: options.$resume)
            Button("Reset typography and paper") {
                options.paper = "Automatic"
                options.font = "System"
                options.size = 18
                options.spacing = 155
                options.width = 680
            }
        }.navigationTitle("Reader").navigationBarTitleDisplayMode(.inline)
    }
}

private extension Color {
    init(hexRGB: String) {
        let n = Int(hexRGB.dropFirst(), radix: 16) ?? 0
        self.init(red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("native.appearance") private var appearance = "System"
    @AppStorage("native.storyOpening") private var storyOpening = "Reader"
    @AppStorage("native.didTour") private var didTour = false
    @AppStorage("native.haptics") private var haptics = true
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationStack {
            Form {
                Section("Reading") {
                    NavigationLink { ReadingSettings() } label: { Label("Reader preferences", systemImage: "textformat.size") }
                    Picker(selection: $storyOpening) {
                        Text("Reader").tag("Reader")
                        Text("Original site").tag("Original site")
                    } label: { Label("Open stories in", systemImage: "safari") }
                }
                Section("AI") {
                    NavigationLink {
                        PromptEditor(title: "Article prompt", key: "ai.articlePrompt", standard: ReadingAssistant.articlePrompt)
                    } label: { Label("Article summary prompt", systemImage: "doc.text") }
                    NavigationLink {
                        PromptEditor(title: "Comments prompt", key: "ai.commentsPrompt", standard: ReadingAssistant.commentsPrompt)
                    } label: { Label("Comments summary prompt", systemImage: "bubble.left.and.bubble.right") }
                }
                Section("Look and feel") {
                    Toggle(isOn: Binding(
                        get: { appearance == "Dark" || (appearance == "System" && colorScheme == .dark) },
                        set: { appearance = $0 ? "Dark" : "Light" }
                    )) { Label("Dark mode", systemImage: "moon.fill") }
                    .accessibilityIdentifier("dark-mode")
                    Toggle(isOn: Binding(
                        get: { appearance == "System" },
                        set: { appearance = $0 ? "System" : (colorScheme == .dark ? "Dark" : "Light") }
                    )) { Label("Use system appearance", systemImage: "circle.lefthalf.filled") }
                    Toggle(isOn: $haptics) { Label("Haptic feedback", systemImage: "waveform") }
                }
                Section("Your Hacker Client") {
                    NavigationLink {
                        Form {
                            Section("Tabs") {
                                Toggle("Saved", isOn: Binding(get: { store.showSavedTab }, set: store.setSavedTabVisible))
                                Toggle("Offline", isOn: Binding(get: { store.showOfflineTab }, set: store.setOfflineTabVisible))
                            }
                            Section("Feeds") {
                                ForEach(FeedKind.allCases.filter { $0 != .top }) { feed in
                                    Toggle(feed.title, isOn: Binding(get: { store.visibleFeeds.contains(feed) },
                                        set: { store.setFeed(feed, visible: $0) }))
                                }
                            }
                        }.navigationTitle("Feeds and tabs")
                    } label: { Label("Feeds and tabs", systemImage: "slider.horizontal.3") }
                    NavigationLink { AccountView() } label: { Label("Hacker News account", systemImage: "person.crop.circle") }
                    Button { didTour = false } label: { Label("Replay welcome tour", systemImage: "play.circle") }
                }
            }.navigationTitle("Settings")
        }
    }
}

private struct PromptEditor: View {
    let title: String
    let key: String
    let standard: String
    @State private var draft: String

    init(title: String, key: String, standard: String) {
        self.title = title
        self.key = key
        self.standard = standard
        _draft = State(initialValue: ReadingAssistant.prompt(UserDefaults.standard.string(forKey: key) ?? "", default: standard))
    }

    var body: some View {
        Form {
            Section {
                TextEditor(text: $draft).frame(minHeight: 160).accessibilityLabel(title)
            } footer: {
                Text("Tell Apple Intelligence what to focus on, how long to be and which style to use. Up to 1,000 characters.")
            }
            Button("Reset to default") { draft = standard }.disabled(draft == standard)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // Saved on leaving, so an open story doesn't start a new summary on every keystroke.
        .onDisappear {
            let text = ReadingAssistant.prompt(draft, default: standard)
            UserDefaults.standard.set(text == standard ? "" : text, forKey: key)
        }
    }
}

struct ClientNotice: View {
    let symbol: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundColor(.secondary)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

struct LoadingStories: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<3) { _ in
                Text("A new story from Hacker News").font(.headline)
                Text("Points and comments").font(.caption)
                Divider()
            }
        }.redacted(reason: .placeholder).accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading stories")
    }
}
