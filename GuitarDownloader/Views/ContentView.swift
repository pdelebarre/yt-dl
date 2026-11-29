import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(DownloadManager.self) private var manager
    @Environment(ToolsModel.self) private var tools
    @State private var input = ""
    @State private var rejected: [String] = []
    @State private var showOptions = true
    @State private var dropTargeted = false
    @State private var previewJob: Job?
    @State private var logJob: Job?
    @FocusState private var inputFocused: Bool

    var body: some View {
        @Bindable var manager = manager

        VStack(spacing: 0) {
            inputBar
            if !tools.missing.isEmpty { ToolsBanner() }
            Divider()
            ZStack {
                Color(nsColor: .underPageBackgroundColor).ignoresSafeArea()
                if manager.jobs.isEmpty {
                    EmptyStateView(highlighted: dropTargeted)
                } else {
                    jobList
                }
            }
            Divider()
            footer
        }
        .dropDestination(for: URL.self) { urls, _ in
            let text = urls.map(\.absoluteString).joined(separator: "\n")
            rejected = manager.add(text: text)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .inspector(isPresented: $showOptions) {
            OptionsView(options: $manager.options)
                .inspectorColumnWidth(min: 270, ideal: 300, max: 380)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    openFolder()
                } label: {
                    Label("Open Folder", systemImage: "folder")
                }
                .help("Open the download folder in Finder")
                Button {
                    showOptions.toggle()
                } label: {
                    Label("Options", systemImage: "slider.horizontal.3")
                }
                .help("Show or hide download options")
            }
        }
        .navigationTitle("Guitar Downloader")
        .navigationSubtitle(subtitle)
        .sheet(item: $previewJob) { job in
            PreviewSheet(job: job)
        }
        .sheet(item: $logJob) { job in
            LogSheet(job: job)
        }
        .onChange(of: manager.options) { _, newValue in
            newValue.save()
        }
        .task {
            await tools.refresh()
            inputFocused = true
        }
        .frame(minWidth: 720, minHeight: 460)
    }

    // MARK: Input

    private var detected: ClassifiedLink? {
        let first = input.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        return LinkClassifier.classify(first, wholePlaylist: manager.options.wholePlaylist)
    }

    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("Paste a YouTube video, playlist or channel link — or an @handle",
                          text: $input)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($inputFocused)
                    .onSubmit(addInput)
                if !input.isEmpty, let link = detected {
                    KindBadge(kind: link.kind)
                        .transition(.scale.combined(with: .opacity))
                }
                Button("Paste", action: paste)
                    .buttonStyle(.borderless)
                    .help("Paste links from the clipboard")
                Button(action: addInput) {
                    Label("Add", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(inputFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08),
                                  lineWidth: inputFocused ? 1.5 : 1)
            )
            .animation(.easeOut(duration: 0.15), value: detected?.kind)

            if !rejected.isEmpty {
                Label("Not a YouTube video, playlist or channel: " + rejected.joined(separator: ", "),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func addInput() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        withAnimation(.spring(duration: 0.3)) {
            rejected = manager.add(text: text)
        }
        if rejected.isEmpty { input = "" }
    }

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        withAnimation(.spring(duration: 0.3)) {
            rejected = manager.add(text: text)
        }
    }

    // MARK: Queue

    private var jobList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(manager.jobs) { job in
                    JobRow(job: job,
                           onPreview: { previewJob = job },
                           onShowLog: { logJob = job })
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                removal: .opacity))
                }
            }
            .padding(18)
            .animation(.spring(duration: 0.35), value: manager.jobs.map(\.id))
        }
    }

    // MARK: Footer

    private var subtitle: String {
        if manager.isRunning {
            let active = manager.jobs.first { $0.status.isActive }
            return active.map { "Downloading · " + $0.name } ?? "Downloading…"
        }
        let n = manager.totalDownloaded
        return n > 0 ? "\(n) new lesson\(n == 1 ? "" : "s") downloaded" : "Ready"
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .foregroundStyle(.secondary)
            Text((manager.options.outputFolder as NSString).abbreviatingWithTildeInPath)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if manager.jobs.contains(where: { $0.status == .done }) && !manager.isRunning {
                Button("Clear Finished") {
                    withAnimation { manager.clearFinished() }
                }
                .buttonStyle(.borderless)
            }
            if manager.isRunning {
                Button(role: .cancel) {
                    manager.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .frame(minWidth: 90)
                }
                .controlSize(.large)
            } else {
                Button {
                    manager.start()
                } label: {
                    Label("Download", systemImage: "arrow.down.circle.fill")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!manager.hasPendingJobs || !tools.missing.isEmpty)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func openFolder() {
        let path = manager.options.outputPath
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    var highlighted: Bool

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 108, height: 108)
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 18, y: 8)
                Image(systemName: "guitars.fill")
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .scaleEffect(highlighted ? 1.08 : 1)
            .animation(.spring(duration: 0.3), value: highlighted)

            VStack(spacing: 6) {
                Text(highlighted ? "Drop to add" : "Add some guitar lessons")
                    .font(.title2.weight(.semibold))
                Text("Paste a link above or drag one here from your browser.\nEach lesson is saved as an MP4 that plays everywhere.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                ExampleCard(kind: .video, text: "One lesson")
                ExampleCard(kind: .playlist, text: "A course, in order")
                ExampleCard(kind: .channel, text: "Every lesson, new ones only")
            }
            .padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(highlighted ? Color.accentColor : Color.clear,
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(14)
        )
    }
}

private struct ExampleCard: View {
    let kind: LinkKind
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: kind.symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            Text(kind.label).font(.headline)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 150, height: 96)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

// MARK: - Missing tools

struct ToolsBanner: View {
    @Environment(ToolsModel.self) private var tools

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("One-time setup needed")
                    .font(.headline)
                Text("This copy was built without its download tools ("
                     + tools.missing.joined(separator: ", ") + "). Rebuild it with build.sh, or install them with Homebrew.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if tools.busy {
                ProgressView().controlSize(.small)
                Text("Installing…").foregroundStyle(.secondary)
            } else if tools.hasBrew {
                Button("Install with Homebrew") {
                    Task { await tools.installMissing() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            } else {
                Button("Get Homebrew first") {
                    NSWorkspace.shared.open(URL(string: "https://brew.sh")!)
                }
                .buttonStyle(.borderedProminent)
                Button("Check Again") { Task { await tools.refresh() } }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.1))
    }
}
