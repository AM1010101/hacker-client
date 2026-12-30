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
    @State private var confirmClearHistory = false

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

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
                    NavigationLink { BlockedUsersView() } label: {
                        HStack {
                            Label("Blocked users", systemImage: "hand.raised")
                            if !store.blockedUsers.isEmpty {
                                Spacer()
                                Text("\(store.blockedUsers.count)").foregroundColor(.secondary)
                            }
                        }
                    }
                    Button(role: .destructive) {
                        confirmClearHistory = true
                    } label: {
                        Label("Clear reading history", systemImage: "trash")
                    }
                    Button { didTour = false } label: { Label("Replay welcome tour", systemImage: "play.circle") }
                }
                Section("About") {
                    if let privacyURL = URL(string: "https://github.com/AM1010101/hacker-client/blob/main/docs/store/privacy-policy.md") {
                        Link(destination: privacyURL) { Label("Privacy Policy", systemImage: "hand.raised.square") }
                    }
                    if let supportURL = URL(string: "https://github.com/AM1010101/hacker-client/issues") {
                        Link(destination: supportURL) { Label("Support & Contact", systemImage: "questionmark.circle") }
                    }
                    if let sourceURL = URL(string: "https://github.com/AM1010101/hacker-client") {
                        Link(destination: sourceURL) { Label("Source Code (GitHub)", systemImage: "chevron.left.forwardslash.chevron.right") }
                    }
                    NavigationLink { OpenSourceLicencesView() } label: {
                        Label("Open-Source Licences", systemImage: "doc.plaintext")
                    }
                    HStack {
                        Label("Version", systemImage: "info.circle")
                        Spacer()
                        Text(appVersion).foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .alert("Clear reading history?", isPresented: $confirmClearHistory) {
                Button("Clear", role: .destructive) { store.clearReadingHistory() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears your read stories, hidden stories, visit timestamps, and saved AI tags on this device.")
            }
        }
    }
}

private struct BlockedUsersView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        List {
            if store.blockedUsers.isEmpty {
                ClientNotice(symbol: "hand.raised", title: "No blocked users", detail: "Use the menu on any story or comment to block a Hacker News user on this device.")
            } else {
                ForEach(store.blockedUsers.sorted(), id: \.self) { username in
                    HStack {
                        Text(username)
                        Spacer()
                        Button("Unblock") { store.unblockUser(username) }
                            .buttonStyle(.borderless)
                    }
                }
                .onDelete { offsets in
                    let sorted = store.blockedUsers.sorted()
                    for index in offsets { store.unblockUser(sorted[index]) }
                }
            }
        }
        .navigationTitle("Blocked Users")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct OpenSourceLicencesView: View {
    var body: some View {
        List {
            Section("Hacker Client") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Copyright © 2026 Andrew Merrin").font(.subheadline.weight(.semibold))
                    Text("Licensed under the GNU General Public License v3.0 (GPLv3). Source code is available on GitHub.")
                        .font(.footnote).foregroundColor(.secondary)
                    if let gplURL = URL(string: "https://github.com/AM1010101/hacker-client/blob/main/LICENSE") {
                        Link("View full GPLv3 Licence on GitHub", destination: gplURL)
                            .font(.footnote)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("@mozilla/readability") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Copyright (c) 2010 Arc90 Inc / Mozilla").font(.subheadline.weight(.semibold))
                    Text(Self.apache2LicenceText)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Open-Source Licences")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let apache2LicenceText = """
                                     Apache License
                               Version 2.0, January 2004
                            http://www.apache.org/licenses/

       TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

       1. Definitions.

          "License" shall mean the terms and conditions for use, reproduction,
          and distribution as defined by Sections 1 through 9 of this document.

          "Licensor" shall mean the copyright owner or entity authorized by
          the copyright owner that is granting the License.

          "Legal Entity" shall mean the union of the acting entity and all
          other entities that control, are controlled by, or are under common
          control with that entity. For the purposes of this definition,
          "control" means (i) the power, direct or indirect, to cause the
          direction or management of such entity, whether by contract or
          otherwise, or (ii) ownership of fifty percent (50%) or more of the
          outstanding shares, or (iii) beneficial ownership of such entity.

          "You" (or "Your") shall mean an individual or Legal Entity
          exercising permissions granted by this License.

          "Source" form shall mean the preferred form for making modifications,
          including but not limited to software source code, documentation
          source, and configuration files.

          "Object" form shall mean any form resulting from mechanical
          transformation or translation of a Source form, including but
          not limited to compiled object code, generated documentation,
          and conversions to other media types.

          "Work" shall mean the work of authorship, whether in Source or
          Object form, made available under the License, as indicated by a
          copyright notice that is included in or attached to the work
          (an example is provided in the Appendix below).

          "Derivative Works" shall mean any work, whether in Source or Object
          form, that is based on (or derived from) the Work and for which the
          editorial revisions, annotations, elaborations, or other modifications
          represent, as a whole, an original work of authorship. For the purposes
          of this License, Derivative Works shall not include works that remain
          separable from, or merely link (or bind by name) to the interfaces of,
          the Work and Derivative Works thereof.

          "Contribution" shall mean any work of authorship, including
          the original version of the Work and any modifications or additions
          to that Work or Derivative Works thereof, that is intentionally
          submitted to Licensor for inclusion in the Work by the copyright owner
          or by an individual or Legal Entity authorized to submit on behalf of
          the copyright owner. For the purposes of this definition, "submitted"
          means any form of electronic, verbal, or written communication sent
          to the Licensor or its representatives, including but not limited to
          communication on electronic mailing lists, source code control systems,
          and issue tracking systems that are managed by, or on behalf of, the
          Licensor for the purpose of discussing and improving the Work, but
          excluding communication that is conspicuously marked or otherwise
          designated in writing by the copyright owner as "Not a Contribution."

          "Contributor" shall mean Licensor and any individual or Legal Entity
          on behalf of whom a Contribution has been received by Licensor and
          subsequently incorporated into the Work.

       2. Grant of Copyright License. Subject to the terms and conditions of
          this License, each Contributor hereby grants to You a perpetual,
          worldwide, non-exclusive, no-charge, royalty-free, irrevocable
          copyright license to reproduce, prepare Derivative Works of,
          publicly display, publicly perform, sublicense, and distribute the
          Work and such Derivative Works in Source or Object form.

       3. Grant of Patent License. Subject to the terms and conditions of
          this License, each Contributor hereby grants to You a perpetual,
          worldwide, non-exclusive, no-charge, royalty-free, irrevocable
          (except as stated in this section) patent license to make, have made,
          use, offer to sell, sell, import, and otherwise transfer the Work,
          where such license applies only to those patent claims licensable
          by such Contributor that are necessarily infringed by their
          Contribution(s) alone or by combination of their Contribution(s)
          with the Work to which such Contribution(s) was submitted. If You
          institute patent litigation against any entity (including a
          cross-claim or counterclaim in a lawsuit) alleging that the Work
          or a Contribution incorporated within the Work constitutes direct
          or contributory patent infringement, then any patent licenses
          granted to You under this License for that Work shall terminate
          as of the date such litigation is filed.

       4. Redistribution. You may reproduce and distribute copies of the
          Work or Derivative Works thereof in any medium, with or without
          modifications, and in Source or Object form, provided that You
          meet the following conditions:

          (a) You must give any other recipients of the Work or
              Derivative Works a copy of this License; and

          (b) You must cause any modified files to bear prominent notices
              stating that You changed the files; and

          (c) You must retain, in the Source form of any Derivative Works
              that You distribute, all copyright, patent, trademark, and
              attribution notices from the Source form of the Work,
              excluding those notices that do not pertain to any part of
              the Derivative Works; and

          (d) If the Work includes a "NOTICE" text file as part of its
              distribution, then any Derivative Works that You distribute must
              include a readable copy of the attribution notices contained
              within such NOTICE file, excluding those notices that do not
              pertain to any part of the Derivative Works, in at least one
              of the following places: within a binary document file distributed
              as part of the Derivative Works; within the Source form or
              documentation, if provided along with the Derivative Works; or,
              within a display generated by the Derivative Works, if and
              wherever such third-party notices normally appear. The contents
              of the NOTICE file are for informational purposes only and
              do not modify the License. You may add Your own attribution
              notices within Derivative Works that You distribute, alongside
              or as an addendum to the NOTICE file from the Work, provided
              that such additional attribution notices cannot be construed
              as modifying the License.

          You may add Your own copyright notice to Your modifications and
          may provide additional or different license terms and conditions
          for use, reproduction, or distribution of Your modifications, or
          for any such Derivative Works as a whole, provided Your use,
          reproduction, and distribution of the Work otherwise complies with
          the conditions stated in this License.

       5. Submission of Contributions. Unless You explicitly state otherwise,
          any Contribution intentionally submitted for inclusion in the Work
          by You to the Licensor shall be under the terms and conditions of
          this License, without any additional terms or conditions.
          Notwithstanding the above, nothing herein shall supersede or modify
          the terms of any separate agreement you may have executed with
          Licensor regarding such Contributions.

       6. Trademarks. This License does not grant permission to use the trade
          names, trademarks, service marks, or product names of the Licensor,
          except as required for reasonable and customary use in describing the
          origin of the Work and reproducing the content of the NOTICE file.

       7. Disclaimer of Warranty. Unless required by applicable law or
          agreed to in writing, Licensor provides the Work (and each
          Contribution) on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS
          OF ANY KIND, either express or implied, including, without limitation,
          any warranties or conditions of TITLE, NON-INFRINGEMENT,
          MERCHANTABILITY, or FITNESS FOR A PARTICULAR PURPOSE. You are solely
          responsible for determining the suitability of the Work and
          assumptions regarding the use of the Work.

       8. Limitation of Liability. In no event and under no legal theory,
          whether in tort (including negligence), contract, or otherwise,
          unless required by applicable law (such as deliberate and grossly
          negligent acts) or agreed to in writing, shall any Contributor be
          liable to You for damages, including any direct, indirect, special,
          incidental, or consequential damages of any character arising as a
          result of this License or out of the use or inability to use the
          Work (including but not limited to damages for loss of goodwill,
          loss of use, data or profits, or business interruption), even if
          any Contributor has been advised of the possibility of such damages.

       9. Accepting Warranty or Liability. While redistributing the Work or
          Derivative Works thereof, You may establish a separate acceptance
          of liability, while accepting support or warranty obligations.

       END OF TERMS AND CONDITIONS
    """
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
