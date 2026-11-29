import AppKit
import SwiftUI

// MARK: - Preview: what a playlist or channel would download

struct PreviewSheet: View {
    @Environment(DownloadManager.self) private var manager
    @Environment(\.dismiss) private var dismiss
    let job: Job
    @State private var entries: [PreviewEntry] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                KindBadge(kind: job.link.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.name).font(.headline).lineLimit(1)
                    Text(loading ? "Looking up videos…"
                                 : "\(entries.count) video\(entries.count == 1 ? "" : "s") match your filters")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
            }
            .padding(16)
            Divider()

            if let error = error {
                ContentUnavailableView("Couldn't read this link", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else if !loading && entries.isEmpty {
                ContentUnavailableView("No videos match", systemImage: "line.3.horizontal.decrease.circle",
                                       description: Text("Try loosening the filters in Options."))
            } else {
                Table(entries) {
                    TableColumn("#") { e in
                        Text("\(e.number)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(36)
                    TableColumn("Title", value: \.title)
                    TableColumn("Length") { e in
                        Text(formatDuration(e.seconds)).monospacedDigit()
                    }
                    .width(64)
                }
            }

            Divider()
            HStack {
                Text("Videos already downloaded are skipped when you download.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 640, height: 520)
        .task {
            let result = await manager.preview(job)
            entries = result.entries
            error = result.error
            loading = false
        }
    }
}

// MARK: - Log

struct LogSheet: View {
    @Environment(\.dismiss) private var dismiss
    let job: Job

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Log · " + job.name).font(.headline).lineLimit(1)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.log.joined(separator: "\n"), forType: .string)
                }
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(job.log.suffix(1500).enumerated()), id: \.offset) { item in
                            Text(item.element)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(item.element.hasPrefix("ERROR") ? Color.red : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .id(item.offset)
                        }
                    }
                    .padding(12)
                }
                .onAppear { proxy.scrollTo(min(job.log.count, 1500) - 1, anchor: .bottom) }
            }
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(width: 720, height: 500)
        .overlay {
            if job.log.isEmpty {
                ContentUnavailableView("No log yet", systemImage: "text.alignleft",
                                       description: Text("It fills in once this link starts downloading."))
            }
        }
    }
}

// MARK: - Settings (⌘,)

struct SettingsView: View {
    @Environment(ToolsModel.self) private var tools

    var body: some View {
        Form {
            Section {
                ForEach(Tools.names, id: \.self) { name in
                    LabeledContent {
                        if let version = tools.versions[name] {
                            HStack(spacing: 6) {
                                if let source = tools.sources[name] {
                                    Text(source).foregroundStyle(.secondary)
                                }
                                Label(version, systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        } else {
                            Label("Not installed", systemImage: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        }
                    } label: {
                        Text(name).font(.body.monospaced())
                    }
                }
            } header: {
                Text("Tools")
            } footer: {
                Text("Guitar Downloader carries its own copies of these tools. YouTube changes often: if downloads start failing, press Update yt-dlp.")
            }

            Section {
                HStack {
                    if !tools.missing.isEmpty {
                        Button("Install Missing") { Task { await tools.installMissing() } }
                            .disabled(tools.busy || !tools.hasBrew)
                    }
                    Button("Update yt-dlp") { Task { await tools.updateAll() } }
                        .disabled(tools.busy || !(Tools.canSelfUpdateYtDlp || tools.hasBrew))
                        .buttonStyle(.borderedProminent)
                    if tools.busy { ProgressView().controlSize(.small) }
                    Spacer()
                    if let message = tools.message {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if !tools.missing.isEmpty && !tools.hasBrew {
                    Text("This copy was built without its tools. Rebuild it with build.sh, or install Homebrew from brew.sh.")
                        .foregroundStyle(.orange)
                }
                if !tools.output.isEmpty {
                    ScrollView {
                        Text(tools.output.suffix(300).joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 150)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 470)
        .task { await tools.refresh() }
    }
}
