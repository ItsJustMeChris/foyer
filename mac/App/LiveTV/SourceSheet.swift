import SwiftUI
import FoyerKit

struct SourceSheet: View {
    let store: LiveTVStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LiveSource
    @State private var remember: Bool
    @State private var working = false
    @State private var load: Task<Void, Never>?
    @State private var error: String?
    @State private var confirming = false

    init(store: LiveTVStore) {
        self.store = store
        _draft = State(initialValue: store.source ?? LiveSource())
        _remember = State(initialValue: store.source == nil || store.remembered)
    }

    private var usesHTTP: Bool {
        [draft.address, draft.guide].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(store.source == nil ? "Add IPTV source" : "TV source", systemImage: "tv")
                .font(.title.bold())
            Group {
                Picker("Source", selection: $draft.kind) {
                    Text("Xtream Codes").tag(LiveSource.Kind.xtream)
                    Text("M3U playlist").tag(LiveSource.Kind.playlist)
                }.pickerStyle(.segmented).labelsHidden()
                    .onChange(of: draft.kind) { _, _ in
                        draft.address = ""
                        draft.username = ""
                        draft.password = ""
                        draft.guide = ""
                    }
                LabeledContent("Name") { TextField("Home TV", text: $draft.name) }
                if draft.kind == .xtream {
                    LabeledContent("Server URL") { TextField("https://tv.example", text: $draft.address) }
                    LabeledContent("Username") { TextField("Username", text: $draft.username) }
                    LabeledContent("Password") { SecureField("Password", text: $draft.password) }
                    Picker("Preferred stream", selection: $draft.useTransportStream) {
                        Text("HLS").tag(false)
                        Text("MPEG-TS").tag(true)
                    }
                } else {
                    LabeledContent("Playlist URL") { SecureField("https://tv.example/playlist.m3u", text: $draft.address) }
                    LabeledContent("Guide URL") { SecureField("XMLTV · Optional", text: $draft.guide) }
                }
                Toggle("Remember on this Mac using Keychain", isOn: $remember)
                if usesHTTP {
                    Text("HTTP sends your login details and TV data without encryption. Only connect on a network you trust.")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Text("This source is shared across Foyer profiles on this Mac.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.disabled(working)
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if store.source != nil {
                    Button("Disconnect", role: .destructive) { confirming = true }.disabled(working)
                        .confirmationDialog("Remove this source and its favourites from this Mac?", isPresented: $confirming) {
                            Button("Remove source", role: .destructive) { store.disconnect(); dismiss() }
                        }
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Cancel") { load?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(working ? "Loading…" : "Connect", action: connect)
                    .disabled(working || draft.address.isEmpty || (draft.kind == .xtream && (draft.username.isEmpty || draft.password.isEmpty)))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.large).padding(28).frame(width: 500)
        .onDisappear { load?.cancel() }
    }

    private func connect() {
        error = nil
        working = true
        var source = draft
        source.name = source.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.name.isEmpty { source.name = "Home TV" }
        source.address = source.address.trimmingCharacters(in: .whitespacesAndNewlines)
        source.guide = source.guide.trimmingCharacters(in: .whitespacesAndNewlines)
        if source.kind == .playlist { source.username = ""; source.password = "" }
        else { source.guide = "" }
        if let old = store.source, old.kind != source.kind || old.address != source.address || old.username != source.username {
            source.id = UUID()
        }
        load = Task {
            defer { working = false }
            do {
                let fresh = try await LiveCatalogue.load(source)
                try Task.checkCancellation()
                store.save(fresh, remember: remember)
                dismiss()
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
