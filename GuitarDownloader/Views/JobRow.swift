import AppKit
import SwiftUI

struct JobRow: View {
    @Environment(DownloadManager.self) private var manager
    let job: Job
    var onPreview: () -> Void
    var onShowLog: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Thumbnail(videoID: job.thumbnailID, kind: job.link.kind, active: job.status.isActive)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    KindBadge(kind: job.link.kind)
                    Text(job.name)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    StatusPill(job: job)
                }

                if job.status.isActive {
                    activeDetails
                } else {
                    idleDetails
                }
            }

            actionsMenu
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(hovering ? 0.12 : 0.06), radius: hovering ? 10 : 5, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(job.status.isActive ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06))
        )
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .contextMenu { menuItems }
    }

    private var activeDetails: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(job.currentTitle.isEmpty ? "Looking up videos…" : job.currentTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if job.status == .starting && job.currentTitle.isEmpty {
                ProgressView()
                    .progressViewStyle(.linear)
            } else {
                ProgressView(value: job.percent, total: 100)
                    .progressViewStyle(.linear)
                    .animation(.linear(duration: 0.2), value: job.percent)
            }
            HStack(spacing: 10) {
                if job.status == .finishing {
                    Text("Adding chapters and artwork…")
                } else {
                    Text(String(format: "%.0f%%", job.percent))
                    if !job.speed.isEmpty { Text(job.speed) }
                    if !job.eta.isEmpty { Text(job.eta + " left") }
                }
                Spacer()
                if job.total > 1 {
                    Text("Video \(job.index) of \(job.total)")
                }
                if job.downloaded > 0 || job.skipped > 0 {
                    Text("· \(job.downloaded) new, \(job.skipped) skipped")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private var idleDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.link.url)
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            switch job.status {
            case .done:
                Text(job.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .failed, .stopped:
                if let error = job.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if job.downloaded > 0 {
                    Text(job.summary).font(.callout).foregroundStyle(.secondary)
                }
            default:
                Text(waitingHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var waitingHint: String {
        switch job.link.kind {
        case .video: return "Ready to download"
        case .playlist: return "Every video of the playlist, in order"
        case .channel: return "All videos you don't have yet"
        }
    }

    private var actionsMenu: some View {
        Menu {
            menuItems
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
    }

    @ViewBuilder
    private var menuItems: some View {
        if job.link.kind != .video {
            Button("Preview Videos…", systemImage: "eye", action: onPreview)
        }
        if job.status == .failed || job.status == .stopped || job.status == .done {
            Button("Download Again", systemImage: "arrow.clockwise") { manager.retry(job) }
        }
        Button("Show in Finder", systemImage: "folder") {
            let url = manager.folderURL(for: job)
            if FileManager.default.fileExists(atPath: url.path), job.lastFile != nil {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                NSWorkspace.shared.open(url)
            }
        }
        Button("Open on YouTube", systemImage: "safari") {
            if let url = URL(string: job.link.url) { NSWorkspace.shared.open(url) }
        }
        Button("Copy Link", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(job.link.url, forType: .string)
        }
        Button("Show Log", systemImage: "text.alignleft", action: onShowLog)
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) {
            withAnimation { manager.remove(job) }
        }
        .disabled(job.status.isActive)
    }
}

// MARK: - Pieces

struct Thumbnail: View {
    let videoID: String?
    let kind: LinkKind
    var active = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: kind.symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            if let id = videoID, let url = URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.clear
                    }
                }
                .id(id)
                .transition(.opacity)
            }
            if active {
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(radius: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(6)
                    .symbolEffect(.pulse, isActive: active)
            }
        }
        .frame(width: 160, height: 90)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}

struct KindBadge: View {
    let kind: LinkKind

    var body: some View {
        Label(kind.label, systemImage: kind.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(Color.accentColor)
            .background(Color.accentColor.opacity(0.13), in: Capsule())
            .fixedSize()
    }
}

struct StatusPill: View {
    let job: Job

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize()
    }

    private var icon: String {
        switch job.status {
        case .waiting: return "clock"
        case .starting: return "magnifyingglass"
        case .downloading: return "arrow.down"
        case .finishing: return "sparkles"
        case .done: return job.failed > 0 ? "checkmark.circle.badge.xmark" : "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .stopped: return "pause.circle.fill"
        }
    }

    private var text: String {
        switch job.status {
        case .waiting: return "Waiting"
        case .starting: return "Looking up"
        case .downloading: return "Downloading"
        case .finishing: return "Finishing"
        case .done: return job.failed > 0 ? "Done, \(job.failed) failed" : "Done"
        case .failed: return "Failed"
        case .stopped: return "Stopped"
        }
    }

    private var color: Color {
        switch job.status {
        case .waiting, .stopped: return .secondary
        case .starting, .downloading, .finishing: return .accentColor
        case .done: return job.failed > 0 ? .orange : .green
        case .failed: return .red
        }
    }
}
