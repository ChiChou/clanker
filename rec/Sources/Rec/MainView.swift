import RecCore
import SwiftUI

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""

    var body: some View {
        Group {
            if let document = model.editing {
                EditorView(document: document).id(document)
            } else {
                browser
            }
        }
        .frame(minWidth: 920, minHeight: 600)
        .foregroundStyle(Theme.text)
        .preferredColorScheme(.dark)
    }

    private var browser: some View {
        HStack(spacing: 0) {
            BrowserPane(query: query)
            Group {
                if model.browserTab == .recordings {
                    RecordingDetail()
                } else {
                    InspectorPane()
                }
            }
            .frame(width: 360)
        }
        .searchable(text: $query, placement: .toolbar,
                    prompt: model.browserTab == .windows ? "Search windows" : "Search recordings")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Show", selection: $model.browserTab) {
                    Label("Record", systemImage: "record.circle").tag(BrowserTab.windows)
                    Label(model.recordings.isEmpty ? "Library" : "Library (\(model.recordings.count))", systemImage: "film.stack")
                        .tag(BrowserTab.recordings)
                }
                .labelStyle(.titleAndIcon)
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            // The window list refreshes itself, so there is no refresh button.
            ToolbarItem(placement: .automatic) {
                Button {
                    model.openRecordingsFolder()
                } label: {
                    Label("Open Recordings Folder", systemImage: "folder")
                }
                .help("Open recordings folder in Finder")
            }
        }
    }
}

func sizeText(_ size: CGSize) -> String {
    "\(Int(size.width))×\(Int(size.height))"
}

// MARK: - Window browser

private struct BrowserPane: View {
    @EnvironmentObject var model: AppModel
    let query: String

    private var filtered: [WindowItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.windows }
        return model.windows.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.appName.localizedCaseInsensitiveContains(q)
        }
    }

    /// Apps with several windows each get a section; apps with one window share the first,
    /// so a list of mostly one-window apps doesn't spend a row on each.
    private var groups: [WindowGroup] {
        var byApp: [(app: String, items: [WindowItem])] = []
        for item in filtered {
            if byApp.last?.app == item.appName {
                byApp[byApp.count - 1].items.append(item)
            } else {
                byApp.append((item.appName, [item]))
            }
        }
        let single = byApp.filter { $0.items.count == 1 }.flatMap(\.items)
        var result = single.isEmpty ? [] : [WindowGroup(id: "", items: single)]
        result += byApp.filter { $0.items.count > 1 }.map { WindowGroup(id: $0.app, items: $0.items) }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.screenGranted {
                Onboarding()
            } else if model.browserTab == .recordings {
                RecordingsList(query: query)
            } else if filtered.isEmpty {
                Placeholder(text: model.windows.isEmpty ? "No windows found" : "No windows match “\(query)”")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 16)], spacing: 18, pinnedViews: .sectionHeaders) {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.items) { item in
                                    let selected = model.selection == item.id
                                    Button {
                                        // A status left by Fit or a recording is about the previous pick.
                                        if model.selection != item.id { model.status = nil }
                                        model.selection = item.id
                                    } label: {
                                        WindowCard(
                                            item: item,
                                            showsApp: group.isShared,
                                            image: model.thumbnails[item.id],
                                            size: selected ? (model.selectedFrame?.size ?? item.window.frame.size) : item.window.frame.size,
                                            selected: selected
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                                        model.selection = item.id
                                        model.startRecording()
                                    })
                                    .help("Double-click to record")
                                    .accessibilityLabel("\(item.appName), \(item.title)")
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                                    .accessibilityAction(named: "Record") {
                                        model.selection = item.id
                                        model.startRecording()
                                    }
                                }
                            } header: {
                                if group.isShared {
                                    GroupHeader(title: "Apps", count: nil, item: nil)
                                } else {
                                    GroupHeader(title: group.id, count: group.items.count, item: group.items[0])
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .onChange(of: query) {
            // A selection the search hides would keep driving the preview and Record.
            if let selection = model.selection, !filtered.contains(where: { $0.id == selection }) {
                model.selection = nil
            }
        }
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

private struct WindowGroup: Identifiable {
    /// The app's name, or empty for the shared group of one-window apps.
    let id: String
    let items: [WindowItem]
    var isShared: Bool { id.isEmpty }
}

private struct GroupHeader: View {
    let title: String
    let count: Int?
    let item: WindowItem?

    var body: some View {
        HStack(spacing: 8) {
            if let item { AppIcon(item: item, size: 18) }
            Text(title).font(.system(size: 13, weight: .semibold))
            if let count {
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 2)
        .background(Theme.background)
    }
}

private struct WindowCard: View {
    let item: WindowItem
    /// In the shared group the card names its app; in an app's own group the header does.
    let showsApp: Bool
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
            .frame(height: 120)
            .background(hover || selected ? Theme.card : Theme.card.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .opacity(selected ? 1 : 0)
            }
            HStack(spacing: 8) {
                if showsApp { AppIcon(item: item, size: 18) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text(showsApp && item.title != item.appName ? "\(item.appName) · \(sizeText(size)) pt" : "\(sizeText(size)) pt")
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

    // In the order a recording is set up: how it will be used, what it shows, its size, the details.
    // No scrolling: the preview takes whatever height the rest leaves.
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ModeCard(mode: .quick, title: "Instant", subtitle: "Ready to post", symbol: "bolt.fill")
                ModeCard(mode: .project, title: "Studio", subtitle: "Edit, then render", symbol: "wand.and.sparkles")
            }
            OutputPreview()
                .frame(maxHeight: .infinity)
                .layoutPriority(-1)
            SizePicker()
            if model.screenGranted && !model.accessibilityGranted {
                AccessibilityBanner()
            }
            InspectorSection(title: "Options", padding: 0) {
                Options()
            }
            ActionBar()
        }
        .padding(16)
        .background(Theme.background.ignoresSafeArea())
    }
}

/// One of the two ways to record, as a card: Instant saves a finished video; Studio records
/// the raw window and keeps everything editable.
private struct ModeCard: View {
    @EnvironmentObject var model: AppModel
    let mode: RecordingMode
    let title: String
    let subtitle: String
    let symbol: String
    @State private var hover = false

    var body: some View {
        let selected = model.recordingMode == mode
        Button {
            model.recordingMode = mode
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(selected ? Theme.accent.opacity(0.13) : (hover ? Theme.card : Theme.panel), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.accent.opacity(0.85) : Theme.separator))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(mode == .quick
              ? "Saves a finished video at the chosen size"
              : "Records the whole window at full resolution; size, framing, zooms and cursor are set in the editor")
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The video sizes as one compact control: a shape and a short name each, the full name below.
private struct SizePicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(title: model.recordingMode == .quick ? "Size" : "Size (editable later)")
                Spacer()
                Text("\(model.preset.name) · \(model.preset.sizeLabel)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 4)
            HStack(spacing: 2) {
                ForEach(VideoPreset.all) { preset in
                    let selected = model.preset == preset
                    Button {
                        model.preset = preset
                    } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2)
                                .strokeBorder(selected ? Theme.accent : Theme.muted.opacity(0.7), lineWidth: 1.3)
                                .aspectRatio(preset.aspectRatio, contentMode: .fit)
                                .frame(width: 18, height: 18)
                            Text(preset.shortName)
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? Theme.text : Theme.text.opacity(0.7))
                        .background(selected ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(preset.name), \(preset.sizeLabel)")
                    .accessibilityLabel("\(preset.name), \(preset.sizeLabel)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.separator))
        }
    }
}

/// What the video frame will look like if recording starts with the window as it is now,
/// with the window's name and the fit badge laid over its bottom edge.
private struct OutputPreview: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let item = model.selectedItem
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Theme.panel)
            if let item, let image = model.thumbnails[item.id] {
                Color.black
                    .aspectRatio(model.preset.aspectRatio, contentMode: .fit)
                    .overlay {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: model.selectionMatchesPreset || model.cropToFill || model.recordingMode == .project ? .fill : .fit)
                            // Matches the recording's crop, which keeps the top of the window.
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(10)
                    .padding(.bottom, 34)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "macwindow").font(.system(size: 24, weight: .light))
                    Text("Select a window").font(.system(size: 12))
                }
                .foregroundStyle(Theme.muted)
            }
            if let item, let frame = model.selectedFrame {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("\(item.appName) · \(sizeText(frame.size)) pt")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    PreviewBadge()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 9)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.separator))
        .frame(minHeight: 150)
    }
}

private struct PreviewBadge: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.selectionMatchesPreset {
            badge("Fits", symbol: "checkmark", color: Theme.ok)
        } else if model.fitBeforeRecording && model.accessibilityGranted && !model.selectionWontFit {
            badge("Resizes", symbol: "arrow.up.left.and.arrow.down.right", color: Theme.muted)
                .help("The window is resized to this shape when recording starts")
        } else if model.recordingMode == .project {
            badge("Framed later", symbol: nil, color: Theme.muted)
                .help("A project records the whole window; framing is set in the editor")
        } else {
            badge(model.cropToFill ? "Cropped" : "Black bars", symbol: "exclamationmark.triangle.fill", color: Theme.warn)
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
        VStack(spacing: 0) {
            OptionToggle(title: "Resize window on record", isOn: $model.fitBeforeRecording,
                         help: "Resize the window to the video's aspect ratio when recording starts")
            RowDivider()
            OptionToggle(title: "Retina (2×)", isOn: $model.useRetina2x,
                         help: "On: one window point becomes two video pixels, so the UI looks large and sharp. Off: one point becomes one pixel, so more of the app fits in the frame.")
            // Studio leaves framing and the cursor to the editor.
            if model.recordingMode == .quick {
                RowDivider()
                OptionToggle(title: "Crop to fill", isOn: $model.cropToFill,
                             help: "If the app won't resize to the video's aspect ratio, crop the sides or the bottom of the window instead of adding black bars")
                RowDivider()
                OptionToggle(title: "Show cursor", isOn: $model.showsCursor, help: "Include the mouse cursor in the video")
            }
            RowDivider()
            OptionToggle(title: "Record system audio", isOn: $model.captureAudio, help: "Include system audio in the video")
            RowDivider()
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
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .help(help)
    }
}

private struct AccessibilityBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text("Accessibility is off, so windows can't be resized.")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Allow") { model.requestAccessibility() }
                .buttonStyle(PillButtonStyle(fill: Theme.accent))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ActionBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let ready = model.selectedItem != nil && !model.isBusy
        VStack(alignment: .leading, spacing: 10) {
            if let status = model.status {
                Callout(text: status)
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
                .help("Start recording (Return, or double-click a window)")
                .disabled(!ready)
            }
        }
    }
}
