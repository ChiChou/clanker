import RecCore
import SwiftUI

struct MainView: View {
    var body: some View {
        HStack(spacing: 0) {
            BrowserPane()
            Theme.separator.frame(width: 1).ignoresSafeArea()
            InspectorPane().frame(width: 300)
        }
        .frame(minWidth: 860, minHeight: 600)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }
}

func sizeText(_ size: CGSize) -> String {
    "\(Int(size.width))×\(Int(size.height))"
}

// MARK: - Window browser

private struct BrowserPane: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""

    private var filtered: [WindowItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.windows }
        return model.windows.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.appName.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Choose a window")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                SearchField(text: $query)
                    .frame(width: 220)
                IconButton(symbol: "arrow.clockwise", help: "Refresh windows") {
                    Task { await model.refreshWindows() }
                }
                IconButton(symbol: "folder", help: "Open recordings folder") {
                    model.openRecordingsFolder()
                }
            }
            .disabled(!model.screenGranted)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            if !model.screenGranted {
                Onboarding()
            } else if filtered.isEmpty {
                Placeholder(text: model.windows.isEmpty ? "No windows found" : "No windows match “\(query)”")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 18) {
                        ForEach(filtered) { item in
                            let selected = model.selection == item.id
                            Button {
                                model.selection = item.id
                            } label: {
                                WindowCard(
                                    item: item,
                                    image: model.thumbnails[item.id],
                                    size: selected ? (model.selectedFrame?.size ?? item.window.frame.size) : item.window.frame.size,
                                    selected: selected
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(item.appName), \(item.title)")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }
}

private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.muted)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct Onboarding: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Rec needs permission to see your windows")
                    .font(.system(size: 17, weight: .semibold))
                Text("If macOS asks you to quit and reopen Rec, do that and you'll land back here.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            VStack(spacing: 8) {
                PermissionRow(title: "Screen Recording",
                              detail: "Lists your windows and records the one you pick. Nothing else on your screen is captured.",
                              granted: model.screenGranted) { model.requestScreenRecording() }
                PermissionRow(title: "Accessibility",
                              detail: "Optional. Resizes the window to fit the video.",
                              granted: model.accessibilityGranted) { model.requestAccessibility() }
            }
            .frame(maxWidth: 420)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let allow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if granted {
                Label("Allowed", systemImage: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.ok)
            } else {
                Button("Allow", action: allow)
                    .buttonStyle(PillButtonStyle(fill: Theme.accent))
                    .accessibilityLabel("Allow \(title)")
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct WindowCard: View {
    let item: WindowItem
    let image: NSImage?
    let size: CGSize
    let selected: Bool
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(10)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 140)
            .background(hover || selected ? Theme.card : Theme.card.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .opacity(selected ? 1 : 0)
            }
            HStack(spacing: 8) {
                AppIcon(item: item, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text(item.title == item.appName ? sizeText(size) : "\(item.appName) · \(sizeText(size))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

// MARK: - Inspector

private struct InspectorPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionTitle(title: "Video size")
                        VStack(spacing: 2) {
                            ForEach(VideoPreset.all) { preset in
                                PresetRow(preset: preset, selected: model.preset == preset) {
                                    model.preset = preset
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(title: "Preview")
                        OutputPreview()
                    }
                    if model.lastRecording != nil {
                        LastRecordingCard()
                    }
                    if model.screenGranted && !model.accessibilityGranted {
                        AccessibilityBanner()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionTitle(title: "Options")
                        Options()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.never)
            Theme.separator.frame(height: 1)
            ActionBar().padding(16)
        }
        .background(Theme.panel.ignoresSafeArea())
    }
}

private struct PresetRow: View {
    let preset: VideoPreset
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(selected ? Theme.accent : Theme.muted.opacity(0.6), lineWidth: 1.2)
                    .aspectRatio(preset.aspectRatio, contentMode: .fit)
                    .frame(width: 18, height: 18)
                Text(preset.name).font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                Spacer()
                Text(preset.sizeLabel)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Theme.text : Theme.text.opacity(0.75))
            .background(selected ? Theme.card : (hover ? Theme.card.opacity(0.5) : .clear), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("\(preset.name), \(preset.sizeLabel)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// What the video frame will look like if recording starts with the window as it is now.
private struct OutputPreview: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.black
                .aspectRatio(model.preset.aspectRatio, contentMode: .fit)
                .overlay {
                    if let item = model.selectedItem, let image = model.thumbnails[item.id] {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: model.selectionMatchesPreset || model.cropToFill ? .fill : .fit)
                    } else {
                        Text("No window selected")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.separator))
                .frame(maxWidth: .infinity, maxHeight: 200)

            if let frame = model.selectedFrame, model.selectedItem != nil {
                HStack(spacing: 6) {
                    Text("Window \(sizeText(frame.size)) pt")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    PreviewBadge()
                }
            }
        }
    }
}

private struct PreviewBadge: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.selectionMatchesPreset {
            badge("Fits", symbol: "checkmark", color: Theme.ok)
        } else if model.fitBeforeRecording && model.accessibilityGranted {
            badge("Resizes on record", symbol: nil, color: Theme.muted)
        } else {
            badge(model.cropToFill ? "Will be cropped" : "Black bars", symbol: "exclamationmark.triangle.fill", color: Theme.warn)
        }
    }

    @ViewBuilder
    private func badge(_ text: String, symbol: String?, color: Color) -> some View {
        Group {
            if let symbol {
                Label(text, systemImage: symbol)
            } else {
                Text(text)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(color)
    }
}

private struct Options: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            OptionToggle(title: "Resize window on record", isOn: $model.fitBeforeRecording,
                         help: "Resize the window to the video's aspect ratio when recording starts")
            OptionToggle(title: "Retina (2×)", isOn: $model.useRetina2x,
                         help: "On: one window point becomes two video pixels, so the UI looks large and sharp. Off: one point becomes one pixel, so more of the app fits in the frame.")
            OptionToggle(title: "Crop to fill", isOn: $model.cropToFill,
                         help: "If the app won't resize to the video's aspect ratio, record a centered crop instead of adding black bars")
            OptionToggle(title: "Show cursor", isOn: $model.showsCursor, help: "Include the mouse cursor in the video")
            OptionToggle(title: "Record system audio", isOn: $model.captureAudio, help: "Include system audio in the video")
            HStack {
                Text("Countdown").font(.system(size: 12))
                Spacer()
                Picker("Countdown", selection: $model.countdownSeconds) {
                    Text("Off").tag(0)
                    Text("3s").tag(3)
                    Text("5s").tag(5)
                    Text("10s").tag(10)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
        }
    }
}

private struct OptionToggle: View {
    let title: String
    @Binding var isOn: Bool
    let help: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .help(help)
    }
}

private struct AccessibilityBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Allow Accessibility to resize windows")
                .font(.system(size: 12, weight: .semibold))
            Text("Rec can still record without it, but can't fit the window to the video size.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow") { model.requestAccessibility() }
                .buttonStyle(PillButtonStyle(fill: Theme.accent))
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct LastRecordingCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Last recording")
            Text(model.lastRecording?.deletingPathExtension().lastPathComponent ?? "")
                .font(.system(size: 12))
                .lineLimit(2)
                .truncationMode(.middle)
            HStack(spacing: 6) {
                Button("Play") { model.openLastRecording() }
                    .buttonStyle(PillButtonStyle(fill: Theme.accent))
                Button("Show in Finder") { model.revealLastRecording() }
                    .buttonStyle(PillButtonStyle(fill: Theme.cardHover))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ActionBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let ready = model.selectedItem != nil && !model.isBusy
        VStack(alignment: .leading, spacing: 10) {
            if let status = model.status {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Button("Fit") { model.fitWindow() }
                    .buttonStyle(BigButtonStyle(fill: Theme.card, foreground: Theme.text))
                    .help("Resize the window to the video's aspect ratio now")
                    .disabled(!ready)

                Button {
                    model.startRecording()
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(.white).frame(width: 8, height: 8)
                        Text("Record")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BigButtonStyle(fill: Theme.accent, foreground: .white))
                .keyboardShortcut(.defaultAction)
                .help("Start recording (Return)")
                .disabled(!ready)
            }
        }
    }
}
