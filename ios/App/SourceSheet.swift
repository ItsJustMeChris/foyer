import FoyerKit
import SwiftUI

struct SourceSheet: View {
    @Environment(Television.self) private var tv
    @Environment(\.dismiss) private var dismiss
    @State var source: LiveSource
    @State private var confirm = false
    @State private var request: Task<Void, Never>?

    private var httpWarning: String? {
        func usesHTTP(_ value: String) -> Bool {
            value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http:")
        }
        if source.kind == .xtream {
            return usesHTTP(source.address) ? "HTTP sends your username and password without encryption. Anyone monitoring the connection can read them." : nil
        }
        let playlist = usesHTTP(source.address), guide = usesHTTP(source.guide)
        guard playlist || guide else { return nil }
        let target = playlist && guide ? "playlist and guide URLs" : playlist ? "playlist URL" : "guide URL"
        return "HTTP sends the \(target) without encryption. Anyone monitoring the connection can read any sign-in details in those links."
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $source.kind) {
                        Text("Xtream Codes").tag(LiveSource.Kind.xtream)
                        Text("M3U playlist").tag(LiveSource.Kind.playlist)
                    }.pickerStyle(.segmented)
                    TextField("Name", text: $source.name)
                    if source.kind == .xtream {
                        TextField("Server URL", text: $source.address).keyboardType(.URL)
                        TextField("Username", text: $source.username).textContentType(.username)
                        SecureField("Password", text: $source.password).textContentType(.password)
                    } else {
                        TextField("Playlist URL", text: $source.address).keyboardType(.URL)
                        TextField("XMLTV guide URL (optional)", text: $source.guide).keyboardType(.URL)
                    }
                    if let httpWarning {
                        Label(httpWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    if tv.demo {
                        Text("Demo mode uses this source for the current session only.")
                    } else {
                        Text("Use HTTPS when your provider offers it. Foyer saves your source in Keychain on this iPhone. Playback requires an iPhone-compatible stream such as HLS.")
                    }
                }
                if let message = tv.error { Text(message).foregroundStyle(.red) }
                Section {
                    Button {
                        source.address = source.address.trimmingCharacters(in: .whitespacesAndNewlines)
                        source.guide = source.guide.trimmingCharacters(in: .whitespacesAndNewlines)
                        if source.kind == .xtream { source.guide = "" }
                        else { source.username = ""; source.password = "" }
                        request = Task { await tv.connect(source, remember: true) }
                    } label: {
                        if tv.loading { ProgressView("Loading stations…") }
                        else { Text(tv.library == nil ? "Connect" : "Save and reload") }
                    }
                    if !tv.source.address.isEmpty {
                        Button("Remove source", role: .destructive) { confirm = true }
                    }
                }
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .disabled(tv.loading)
            .navigationTitle("IPTV source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { request?.cancel(); dismiss() }
                }
            }
            .confirmationDialog("Remove this source and its favourites?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Remove source", role: .destructive) { tv.remove() }
            }
            .onDisappear { request?.cancel() }
        }
    }
}
