import AppKit
import SwiftUI

/// Holds the settings being edited. Every change is saved to config.json and applied a moment later.
final class SettingsModel: ObservableObject {
    @Published var config: Config { didSet { if !loading { scheduleSave() } } }
    /// Which pane is showing.
    @Published var tab = 0
    /// Logos for stations that aren't added yet (suggestions, search results), by stream.
    @Published var previewLogos: [String: NSImage] = [:]
    private var requestedLogos = Set<String>()
    let library: SourceLibrary
    let player: Player
    /// Applies saved settings to the running app.
    var apply: (Config) -> Void = { _ in }
    var connectSpotify: () -> Void = {}
    var disconnectSpotify: () -> Void = {}
    /// The global hotkey is paused while a new one is being recorded.
    var setRecording: (Bool) -> Void = { _ in }
    /// Re-reads config.json after editing it by hand.
    var reloadFromFile: () -> Void = {}

    private var loading = false
    private var pending: DispatchWorkItem?

    init(config: Config, library: SourceLibrary, player: Player) {
        self.config = config
        self.library = library
        self.player = player
    }

    /// Takes settings changed elsewhere (the file, Connect Spotify) without saving them again.
    func reload(_ config: Config) {
        pending?.cancel()
        loading = true
        self.config = config
        loading = false
    }

    func refresh() { objectWillChange.send() }

    func loadLogos(for entries: [LiveStations.Entry]) {
        let wanted = entries.filter { requestedLogos.insert($0.stream).inserted }
        guard !wanted.isEmpty else { return }
        Task { @MainActor in
            let logos = await LiveStations.logos(for: wanted)
            self.previewLogos.merge(logos) { _, new in new }
        }
    }

    private func scheduleSave() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do {
                try self.config.save()
            } catch {
                log("couldn't save settings: \(error.localizedDescription)")
            }
            self.apply(self.config)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView(selection: $model.tab) {
            GeneralPane(model: model).tabItem { Label("General", systemImage: "gearshape") }.tag(0)
            KeysPane(model: model).tabItem { Label("Keys", systemImage: "keyboard") }.tag(1)
            SpotifyPane(model: model).tabItem { Label("Spotify", systemImage: "music.note") }.tag(2)
            RadioPane(model: model).tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }.tag(3)
            StreamsPane(model: model).tabItem { Label("Streams", systemImage: "play.rectangle") }.tag(4)
        }
        .frame(width: 660, height: 600)
    }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var player: Player

    init(model: SettingsModel) {
        self.model = model
        self.player = model.player
    }

    private static let allTabs: [(id: String, title: String)] = [
        ("leonida", "Leonida Radio (GTA VI stations)"), ("spotify", "Spotify (your playlists)"),
        ("radio", "Radio (live stations)"), ("streams", "Streams (YouTube and Twitch)"),
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("Hotkey") {
                    HotkeyField(spec: $model.config.hotkey, onRecording: model.setRecording)
                }
            } header: {
                Text("Open Radio Menu")
            } footer: {
                Text("Hold it to drop the strip down and let go to tune in, or tap it to keep the strip open. "
                     + "It can be a key with ⌃ ⌥ ⇧ ⌘ (like ⌃⌥R), a function key (like F5), or two or more "
                     + "modifiers on their own (like ⌃⌘).")
                    .footnote()
            }

            Section("Playing") {
                LabeledContent("Start after resting on a station") {
                    HStack {
                        Slider(value: $model.config.autoPlayDelay, in: 0...2, step: 0.1).frame(width: 180)
                        Text(model.config.autoPlayDelay == 0 ? "Off" : String(format: "%.1f s", model.config.autoPlayDelay))
                            .monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Toggle("Shuffle Spotify stations (start on a random song)", isOn: Binding(
                    get: { player.shuffle },
                    set: { if $0 != player.shuffle { player.toggleShuffle() } }))
            }

            Section {
                ForEach(tabOrder, id: \.self) { id in
                    let on = model.config.sources.contains(id)
                    HStack {
                        Toggle(Self.allTabs.first { $0.id == id }?.title ?? id, isOn: Binding(
                            get: { on },
                            set: { enabled in
                                if enabled { model.config.sources.append(id) }
                                else if model.config.sources.count > 1 { model.config.sources.removeAll { $0 == id } }
                            }))
                        Spacer()
                        if on {
                            Button { move(id, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(model.config.sources.first == id)
                            Button { move(id, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(model.config.sources.last == id)
                        }
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("Tabs")
            } footer: {
                Text("Swipe up and down (or ↑ ↓) on the strip to switch tabs.").footnote()
            }

            Section {
                HStack {
                    Button("Open Settings File") { NSWorkspace.shared.open(Config.url) }
                    Button("Reload Settings File") { model.reloadFromFile() }
                    Button("Restore Default Keys") {
                        let d = Config()
                        for action in KeyAction.allCases { model.config[keyPath: action.keyPath] = d[keyPath: action.keyPath] }
                        model.config.hotkey = d.hotkey
                    }
                }
            } footer: {
                Text("Everything here is saved in config.json, which you can also edit by hand.")
                    .footnote()
            }
        }
        .formStyle(.grouped)
    }

    /// Tabs that are on, in order, then the ones that are off.
    private var tabOrder: [String] {
        let on = model.config.sources.filter { id in Self.allTabs.contains { $0.id == id } }
        return on + Self.allTabs.map(\.id).filter { !on.contains($0) }
    }

    private func move(_ id: String, by delta: Int) {
        guard let i = model.config.sources.firstIndex(of: id) else { return }
        let j = i + delta
        guard model.config.sources.indices.contains(j) else { return }
        model.config.sources.swapAt(i, j)
    }
}

// MARK: Keys

private struct KeysPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(KeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        HStack(spacing: 6) {
                            ForEach(model.config[keyPath: action.keyPath], id: \.self) { name in
                                KeyChip(name: name) {
                                    model.config[keyPath: action.keyPath].removeAll { $0 == name }
                                }
                                .disabled(model.config[keyPath: action.keyPath].count == 1)
                            }
                            KeyField { name in
                                if !model.config[keyPath: action.keyPath].contains(name) {
                                    model.config[keyPath: action.keyPath].append(name)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("While the strip is open")
            } footer: {
                Text("Click + and press a key to add it. Trackpad swipes always work too: left and right to "
                     + "browse, up and down to change tab.")
                    .footnote()
            }
        }
        .formStyle(.grouped)
    }
}

private struct KeyChip: View {
    let name: String
    let remove: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 3) {
            Text(KeyBindings.glyph(name)).font(.system(size: 12, weight: .semibold))
            if enabled {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
    }
}

/// Watches the keyboard while recording a key or a shortcut.
private final class KeyRecorder: ObservableObject {
    @Published var recording = false
    /// Modifiers held so far, shown while recording a shortcut.
    @Published var held: NSEvent.ModifierFlags = []
    private var monitor: Any?
    private var peak: NSEvent.ModifierFlags = []

    /// `shortcut`: modifiers count (and can be the whole shortcut). Otherwise a single plain key.
    func start(shortcut: Bool, done: @escaping (String?) -> Void) {
        stop()
        recording = true
        peak = []
        held = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            let mods = e.modifierFlags.intersection([.control, .option, .shift, .command])
            if e.type == .flagsChanged {
                guard shortcut else { return e }
                if mods.isEmpty {
                    if ([.control, .option, .shift, .command] as [NSEvent.ModifierFlags]).filter({ self.peak.contains($0) }).count >= 2 {
                        let spec = KeyBindings.spec(flags: self.peak, key: nil)
                        self.stop()
                        done(spec)
                    }
                    self.peak = []
                } else {
                    self.peak.formUnion(mods)
                }
                self.held = mods
                return e
            }
            if mods.isEmpty && e.keyCode == 53 { // Esc cancels
                self.stop()
                done(nil)
                return nil
            }
            guard let name = KeyBindings.name(for: Int(e.keyCode)) else { NSSound.beep(); return nil }
            if shortcut {
                let functionKey = name.hasPrefix("f") && Int(name.dropFirst()) != nil
                guard !mods.isEmpty || functionKey else { NSSound.beep(); return nil } // a plain letter would block typing it
                let spec = KeyBindings.spec(flags: mods, key: name)
                self.stop()
                done(spec)
            } else {
                self.stop()
                done(name)
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        held = []
    }

    deinit { stop() }
}

private struct HotkeyField: View {
    @Binding var spec: String
    var onRecording: (Bool) -> Void
    @StateObject private var recorder = KeyRecorder()

    var body: some View {
        HStack {
            Button {
                if recorder.recording {
                    recorder.stop()
                    onRecording(false)
                } else {
                    onRecording(true)
                    recorder.start(shortcut: true) { new in
                        if let new { spec = new }
                        onRecording(false)
                    }
                }
            } label: {
                Text(recorder.recording
                     ? (recorder.held.isEmpty ? "Press a shortcut…" : KeyBindings.modifierLabel(recorder.held) + "…")
                     : (KeyBindings.parseHotkey(spec)?.3 ?? spec))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(minWidth: 130)
            }
            if recorder.recording {
                Text("Esc to cancel").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onDisappear { if recorder.recording { recorder.stop(); onRecording(false) } }
    }
}

private struct KeyField: View {
    var add: (String) -> Void
    @StateObject private var recorder = KeyRecorder()

    var body: some View {
        Button {
            if recorder.recording { recorder.stop() } else { recorder.start(shortcut: false) { if let n = $0 { add(n) } } }
        } label: {
            if recorder.recording { Text("Press a key…").font(.caption) } else { Image(systemName: "plus") }
        }
        .buttonStyle(.borderless)
        .onDisappear { recorder.stop() }
    }
}

// MARK: Spotify

private struct SpotifyPane: View {
    @ObservedObject var model: SettingsModel
    @State private var newLink = ""
    @State private var linkProblem: String?

    private var account: SpotifyAccount { model.library.spotifyAccount }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Image(systemName: statusIcon).foregroundStyle(statusColor).font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle).font(.headline)
                        Text(statusDetail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    if !account.isConnected {
                        Button("Connect Spotify") { model.connectSpotify() }
                            .disabled(model.config.spotifyClientId.trimmingCharacters(in: .whitespaces).count != 32)
                    } else {
                        if !account.canControlPlayback || !account.canReadHistory {
                            Button("Reconnect") { model.connectSpotify() }
                        }
                        Button("Disconnect") { model.disconnectSpotify() }
                    }
                }
            }

            Section {
                Picker("Show", selection: $model.config.spotifyLimit) {
                    ForEach(Array(Set([10, 20, 30, 50, 100, model.config.spotifyLimit]).subtracting([0])).sorted(),
                            id: \.self) { n in
                        Text("The \(n) most recently played").tag(n)
                    }
                    Text("Everything in your library").tag(0)
                }
            } header: {
                Text("Spotify tab")
            } footer: {
                Text("Playlists, albums and artists you've played lately come first, newest first, then the rest of "
                     + "your library. It catches up when the strip closes, so tiles never move while you're browsing.")
                    .footnote()
            }

            Section {
                LabeledContent("Client ID") {
                    TextField("Client ID", text: $model.config.spotifyClientId)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
                LabeledContent("Redirect URI") {
                    HStack {
                        Text(SpotifyAccount.redirectURI).textSelection(.enabled).font(.system(.callout, design: .monospaced))
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SpotifyAccount.redirectURI, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .help("Copy")
                    }
                }
                Button("Open Spotify Developer Dashboard") { NSWorkspace.shared.open(SpotifyAccount.dashboardURL) }
            } header: {
                Text("Your Spotify developer app")
            } footer: {
                Text("On the dashboard choose Create app, tick Web API, and add the Redirect URI above. Then paste "
                     + "the app's Client ID here. Spotify only runs these apps while the account that owns them has Premium.")
                    .footnote()
            }

            Section {
                ForEach(model.config.spotify, id: \.self) { link in
                    HStack {
                        Text(link).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button(role: .destructive) { model.config.spotify.removeAll { $0 == link } } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("Spotify link", text: $newLink, prompt: Text("Paste a Spotify playlist, album or artist link"))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                        .onSubmit(addLink)
                    Button("Add", action: addLink).disabled(newLink.isEmpty)
                }
                if let linkProblem { Text(linkProblem).foregroundStyle(.red).font(.caption) }
            } header: {
                Text("More in the Spotify tab")
            } footer: {
                Text("In Spotify: Share › Copy link. These always show, after your recent ones.").footnote()
            }
        }
        .formStyle(.grouped)
    }

    private func addLink() {
        guard Spotify.uri(from: newLink) != nil else {
            linkProblem = "That isn't a Spotify playlist, album or artist link."
            return
        }
        linkProblem = nil
        if !model.config.spotify.contains(newLink) { model.config.spotify.append(newLink) }
        newLink = ""
    }

    private var statusIcon: String {
        !account.isConnected ? "xmark.circle" : account.canControlPlayback ? "checkmark.circle.fill" : "exclamationmark.circle"
    }
    private var statusColor: Color { !account.isConnected ? .secondary : account.canControlPlayback ? .green : .orange }
    private var statusTitle: String {
        !account.isConnected ? "Not connected" : account.canControlPlayback ? "Connected" : "Connected, but not for playback"
    }
    private var statusDetail: String {
        if !account.isConnected {
            return "Spotify stations still play, but Spotify's window may pop up, and the Spotify tab can't list your playlists."
        }
        if !account.canControlPlayback {
            return "Reconnect once to let Radio Menu start stations without showing Spotify."
        }
        if !account.canReadHistory {
            return "Reconnect once so the Spotify tab can list what you've played in Spotify first. Until then it "
                + "goes by what you've played from Radio Menu."
        }
        return "Your playlists are in the Spotify tab, and stations play without Spotify's window."
    }
}

// MARK: Radio

private struct RadioPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var library: SourceLibrary
    @State private var query = ""
    @State private var results: [RadioDirectory.Result] = []
    @State private var searching = false
    @State private var searched = false
    @State private var editing: LiveStations.Entry?
    @State private var manualName = ""
    @State private var manualStream = ""

    init(model: SettingsModel) {
        self.model = model
        self.library = model.library
    }

    var body: some View {
        Form {
            Section("Your stations") {
                if model.config.stations.isEmpty {
                    Text("No stations yet. Add some below.").foregroundStyle(.secondary)
                }
                ForEach(model.config.stations) { e in
                    HStack(spacing: 10) {
                        logo(for: e)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name).font(.body.weight(.semibold))
                            Text(LiveStations.detail(e)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Group {
                            Button { move(e, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(model.config.stations.first == e)
                            Button { move(e, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(model.config.stations.last == e)
                            Button { editing = e } label: { Image(systemName: "pencil") }.help("Edit")
                            Button(role: .destructive) { model.config.stations.removeAll { $0 == e } } label: {
                                Image(systemName: "minus.circle")
                            }
                            .help("Remove")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            Section {
                HStack {
                    TextField("Search", text: $query, prompt: Text("Search by name or call sign (KEXP, WFMU, jazz…)"))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                        .onSubmit(search)
                    Button("Search", action: search).disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if searching { ProgressView().controlSize(.small) }
                if searched && !searching && results.isEmpty { Text("No stations found.").foregroundStyle(.secondary) }
                ForEach(results) { r in
                    row(name: r.entry.name, detail: r.detail, entry: r.entry)
                }
            } header: {
                Text("Find a station")
            } footer: {
                Text("Searches Radio Browser, a free directory of more than 50,000 stations' streams.")
                    .footnote()
            }

            Section {
                TextField("Name", text: $manualName, prompt: Text("Station name")).textFieldStyle(.roundedBorder).labelsHidden()
                HStack {
                    TextField("Stream link", text: $manualStream,
                              prompt: Text("Stream link from the station's Listen page (a direct stream, .pls or .m3u)"))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                    Button("Add") {
                        model.config.stations.append(LiveStations.Entry(name: manualName.trimmingCharacters(in: .whitespaces),
                                                                        stream: manualStream.trimmingCharacters(in: .whitespaces)))
                        manualName = ""
                        manualStream = ""
                    }
                    .disabled(manualName.trimmingCharacters(in: .whitespaces).isEmpty
                              || URL(string: manualStream.trimmingCharacters(in: .whitespaces))?.scheme?.hasPrefix("http") != true)
                }
            } header: {
                Text("Add by link")
            }

            ForEach(groups, id: \.self) { group in
                Section(group) {
                    ForEach(LiveStations.suggestions.filter { $0.group == group }) { s in
                        row(name: s.entry.name, detail: LiveStations.detail(s.entry)
                            + (s.entry.nowPlaying == nil ? "" : " · shows songs"), entry: s.entry)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { model.loadLogos(for: LiveStations.suggestions.map(\.entry)) }
        .sheet(item: $editing) { e in
            StationEditor(entry: e) { updated in
                if let i = model.config.stations.firstIndex(where: { $0.id == e.id }) { model.config.stations[i] = updated }
                editing = nil
            } cancel: { editing = nil }
        }
    }

    private var groups: [String] {
        LiveStations.suggestions.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func row(name: String, detail: String, entry: LiveStations.Entry) -> some View {
        let added = model.config.stations.contains { $0.stream == entry.stream }
        return HStack(spacing: 10) {
            logo(for: entry)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if added {
                Text("Added").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Add") { model.config.stations.append(entry) }
            }
        }
    }

    @ViewBuilder private func logo(for e: LiveStations.Entry) -> some View {
        let id = LiveStations.streamURL(e).map(LiveStations.id(for:)) ?? ""
        if let image = library.artwork[id] ?? model.previewLogos[id] {
            Image(nsImage: image).resizable().frame(width: 30, height: 30).clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: Channel.palette(for: e.name), startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 30, height: 30)
                .overlay(Text(Channel.initials(e.name)).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white))
        }
    }

    private func move(_ e: LiveStations.Entry, by delta: Int) {
        guard let i = model.config.stations.firstIndex(of: e), model.config.stations.indices.contains(i + delta) else { return }
        model.config.stations.swapAt(i, i + delta)
    }

    private func search() {
        let q = query
        searching = true
        Task { @MainActor in
            results = await RadioDirectory.search(q)
            model.loadLogos(for: results.map(\.entry))
            searching = false
            searched = true
        }
    }
}

private struct StationEditor: View {
    @State var entry: LiveStations.Entry
    let save: (LiveStations.Entry) -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit \(entry.name)").font(.headline)
            Form {
                TextField("Name", text: $entry.name)
                TextField("Stream link", text: $entry.stream)
                TextField("Frequency", text: optional(\.frequency), prompt: Text("90.3"))
                TextField("City", text: optional(\.city), prompt: Text("Seattle"))
                TextField("Logo link", text: optional(\.logo), prompt: Text("https://…/logo.png"))
                TextField("Logo background", text: optional(\.logoBackground), prompt: Text("#000000, or empty to fill"))
                TextField("Playlist page", text: optional(\.nowPlaying), prompt: Text("https://spinitron.com/CALLSIGN/"))
            }
            Text("The playlist page shows the song that's on, if the station logs its songs on Spinitron. "
                 + "Many stations also send the song in their stream, which Radio Menu picks up on its own.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { save(entry) }.keyboardShortcut(.defaultAction)
                    .disabled(entry.name.isEmpty || URL(string: entry.stream)?.scheme?.hasPrefix("http") != true)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func optional(_ key: WritableKeyPath<LiveStations.Entry, String?>) -> Binding<String> {
        Binding(get: { entry[keyPath: key] ?? "" },
                set: { entry[keyPath: key] = $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 })
    }
}

// MARK: Streams

private struct StreamsPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var library: SourceLibrary
    @State private var link = ""
    @State private var problem: String?
    @State private var adding = false

    init(model: SettingsModel) {
        self.model = model
        self.library = model.library
    }

    var body: some View {
        Form {
            Section {
                if model.config.streams.isEmpty {
                    Text("No streams yet.").foregroundStyle(.secondary)
                }
                ForEach($model.config.streams) { $e in
                    HStack(spacing: 10) {
                        thumbnail(for: e)
                        VStack(alignment: .leading, spacing: 1) {
                            TextField("Name", text: $e.name).labelsHidden().textFieldStyle(.plain).font(.body.weight(.semibold))
                            Text(e.url).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Group {
                            Button { move(e, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(model.config.streams.first == e)
                            Button { move(e, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(model.config.streams.last == e)
                            Button(role: .destructive) { model.config.streams.removeAll { $0 == e } } label: {
                                Image(systemName: "minus.circle")
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Your streams")
            }

            Section {
                Toggle("Show the video window", isOn: $model.config.streamVideo)
            } header: {
                Text("Playing")
            } footer: {
                Text("Turn this off to hear streams without their video. The player keeps running out of sight, "
                     + "and the site is told it's on screen. It still downloads the video, so it uses as much data "
                     + "as watching. YouTube's and Twitch's rules ask apps to keep their player visible, so this "
                     + "goes against them.")
                    .footnote()
            }

            Section {
                HStack {
                    TextField("Stream link", text: $link, prompt: Text("Paste a YouTube or Twitch link"))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(link.isEmpty || adding)
                }
                if adding { ProgressView().controlSize(.small) }
                if let problem { Text(problem).foregroundStyle(.red).font(.caption) }
            } header: {
                Text("Add a stream")
            } footer: {
                Text("A channel link (like youtube.com/@LofiGirl or twitch.tv/name) plays whatever it's streaming live. "
                     + "Streams play in a small video window you can drag, resize or close, unless you turn it off above.")
                    .footnote()
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func thumbnail(for e: WebStream.Entry) -> some View {
        if let image = library.artwork["web:\(e.url)"] {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 48, height: 27).clipShape(RoundedRectangle(cornerRadius: 3))
        } else {
            RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.1)).frame(width: 48, height: 27)
                .overlay(Image(systemName: "play.fill").font(.caption).foregroundStyle(.secondary))
        }
    }

    private func move(_ e: WebStream.Entry, by delta: Int) {
        guard let i = model.config.streams.firstIndex(of: e), model.config.streams.indices.contains(i + delta) else { return }
        model.config.streams.swapAt(i, i + delta)
    }

    private func add() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let stream = WebStream(link: text) else {
            problem = "That isn't a YouTube or Twitch link."
            return
        }
        guard !model.config.streams.contains(where: { $0.url == text }) else {
            problem = "That stream is already in your list."
            return
        }
        problem = nil
        adding = true
        Task { @MainActor in
            let info = await stream.info()
            let name: String
            switch stream {
            case .twitch(let channel): name = channel
            case .youtubeChannel: name = info.author ?? text
            case .youtubeVideo: name = info.author ?? info.title ?? text
            }
            if case .youtubeChannel = stream, info.title == nil {
                problem = "Added. That channel isn't streaming right now, so it'll say so until it goes live."
            }
            model.config.streams.append(WebStream.Entry(name: name, url: text))
            link = ""
            adding = false
        }
    }
}

private extension Text {
    /// Section notes: quieter, and lined up on the left like the rows above them.
    func footnote() -> some View {
        foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }
}
