import AppKit
import SwiftUI

struct OptionsView: View {
    @Binding var options: DownloadOptions

    var body: some View {
        Form {
            Section {
                HStack {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(Color.accentColor)
                    Text((options.outputFolder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Change…", action: chooseFolder)
                }
            } header: {
                Text("Save to")
            } footer: {
                Text("Sorted by channel. Playlists keep their lesson order.")
            }

            Section("Format") {
                Picker("Quality", selection: $options.quality) {
                    ForEach(Quality.allCases) { q in
                        Text(q.label).tag(q)
                    }
                }
                .disabled(options.audioOnly)
                Toggle("Audio only (.m4a)", isOn: $options.audioOnly)
                Toggle("Subtitles (English, French)", isOn: $options.subtitles)
                Toggle("Save description (tab links)", isOn: $options.saveDescription)
            }

            Section {
                TextField("Title contains", text: $options.titleFilter, prompt: Text("lesson|blues"))
                Stepper(value: $options.minMinutes, in: 0...120) {
                    LabeledContent("Minimum length",
                                   value: options.minMinutes == 0 ? "Any" : "\(options.minMinutes) min")
                }
                Toggle("Uploaded after", isOn: $options.useDateFilter.animation())
                if options.useDateFilter {
                    DatePicker("Date", selection: $options.uploadedAfter, displayedComponents: .date)
                }
                Stepper(value: $options.maxNewVideos, in: 0...2000, step: 5) {
                    LabeledContent("Max new videos",
                                   value: options.maxNewVideos == 0 ? "All" : "\(options.maxNewVideos)")
                }
            } header: {
                Text("Filter playlists and channels")
            } footer: {
                Text("Separate words with | to match any of them. Videos you already have are always skipped.")
            }

            Section {
                Toggle("Whole playlist from video links", isOn: $options.wholePlaylist)
                Picker("Use login from", selection: $options.browser) {
                    ForEach(Browser.allCases) { b in
                        Text(b.label).tag(b)
                    }
                }
            } header: {
                Text("YouTube")
            } footer: {
                Text("A browser login lets you get members-only or age-restricted lessons.")
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Where should guitar lessons be saved?"
        panel.directoryURL = URL(fileURLWithPath: options.outputPath)
        if panel.runModal() == .OK, let url = panel.url {
            options.outputFolder = url.path
        }
    }
}
