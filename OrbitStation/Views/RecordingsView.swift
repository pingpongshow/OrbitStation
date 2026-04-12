import SwiftUI
import UniformTypeIdentifiers

struct RecordingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var recordings: [Recording] = []
    @State private var selectedRecording: Recording?
    @State private var sortOrder: SortOrder = .dateDescending
    @State private var searchText = ""
    @State private var filterType: RecordingType? = nil

    var filteredRecordings: [Recording] {
        var result = recordings

        if !searchText.isEmpty {
            result = result.filter {
                $0.satelliteName.localizedCaseInsensitiveContains(searchText) ||
                $0.filename.localizedCaseInsensitiveContains(searchText)
            }
        }

        if let type = filterType {
            result = result.filter { $0.type == type }
        }

        switch sortOrder {
        case .dateDescending:
            result.sort { $0.date > $1.date }
        case .dateAscending:
            result.sort { $0.date < $1.date }
        case .nameAscending:
            result.sort { $0.filename < $1.filename }
        case .sizeDescending:
            result.sort { $0.fileSize > $1.fileSize }
        }

        return result
    }

    var body: some View {
        HSplitView {
            // Recording list
            VStack(spacing: 0) {
                // Toolbar
                HStack {
                    TextField("Search...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)

                    Picker("Type", selection: $filterType) {
                        Text("All").tag(nil as RecordingType?)
                        ForEach(RecordingType.allCases) { type in
                            Text(type.rawValue).tag(type as RecordingType?)
                        }
                    }
                    .frame(width: 120)

                    Picker("Sort", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .frame(width: 150)

                    Spacer()

                    Button {
                        loadRecordings()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        openRecordingsFolder()
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.bordered)
                }
                .padding()

                Divider()

                // Recording list
                if filteredRecordings.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "recordingtape")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No recordings found")
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filteredRecordings, selection: $selectedRecording) { recording in
                        RecordingRow(recording: recording)
                            .tag(recording)
                            .contextMenu {
                                Button("Show in Finder") {
                                    showInFinder(recording)
                                }
                                Button("Delete", role: .destructive) {
                                    deleteRecording(recording)
                                }
                            }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 400)

            // Recording detail / playback
            VStack {
                if let recording = selectedRecording {
                    RecordingDetailView(recording: recording)
                } else {
                    Text("Select a recording to view details")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 400)
        }
        .onAppear {
            loadRecordings()
        }
    }

    private func loadRecordings() {
        let recordingPath = appState.recordingPath
        let fileManager = FileManager.default

        guard let contents = try? fileManager.contentsOfDirectory(
            at: URL(fileURLWithPath: recordingPath),
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey]
        ) else {
            recordings = []
            return
        }

        recordings = contents.compactMap { url -> Recording? in
            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else {
                return nil
            }

            let filename = url.lastPathComponent
            let ext = url.pathExtension.lowercased()

            let type: RecordingType
            switch ext {
            case "wav", "flac":
                type = .audio
            case "cf32", "cs16", "cu8":
                type = .iq
            default:
                return nil
            }

            // Parse satellite name from filename (assumes pattern: SATELLITE_DATE_TIME.ext)
            let components = filename.replacingOccurrences(of: ".\(ext)", with: "").split(separator: "_")
            let satelliteName = components.first.map(String.init) ?? "Unknown"

            return Recording(
                id: UUID(),
                filename: filename,
                url: url,
                satelliteName: satelliteName,
                date: (attributes[.creationDate] as? Date) ?? Date(),
                duration: 0, // Would need to read file to get duration
                fileSize: (attributes[.size] as? Int64) ?? 0,
                type: type,
                frequency: nil,
                sampleRate: nil
            )
        }
    }

    private func openRecordingsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: appState.recordingPath))
    }

    private func showInFinder(_ recording: Recording) {
        NSWorkspace.shared.selectFile(recording.url.path, inFileViewerRootedAtPath: "")
    }

    private func deleteRecording(_ recording: Recording) {
        try? FileManager.default.removeItem(at: recording.url)
        loadRecordings()
    }
}

struct RecordingRow: View {
    let recording: Recording

    var body: some View {
        HStack {
            Image(systemName: recording.type.icon)
                .foregroundColor(recording.type.color)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(recording.filename)
                    .font(.headline)
                    .lineLimit(1)

                HStack {
                    Text(recording.satelliteName)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text("•")
                        .foregroundColor(.secondary)

                    Text(recording.date, format: .dateTime)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Text(formatFileSize(recording.fileSize))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func formatFileSize(_ size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

struct RecordingDetailView: View {
    let recording: Recording

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading) {
                    Text(recording.filename)
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text(recording.satelliteName)
                        .foregroundColor(.secondary)
                }

                Spacer()

                HStack {
                    Text(recording.type.rawValue)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(recording.type.color.opacity(0.2))
                        .foregroundColor(recording.type.color)
                        .cornerRadius(4)
                }
            }
            .padding()

            Divider()

            // Spectrogram / waveform
            if recording.type == .audio {
                SpectrogramView(audioURL: recording.url)
            } else {
                // IQ visualization placeholder
                VStack {
                    Image(systemName: "waveform.path")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("IQ data visualization")
                        .foregroundColor(.secondary)
                    Text("Open in external application for analysis")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            }

            Divider()

            // Metadata
            GroupBox("Recording Info") {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow {
                        Text("Date:")
                            .foregroundColor(.secondary)
                        Text(recording.date, format: .dateTime)
                    }

                    GridRow {
                        Text("Size:")
                            .foregroundColor(.secondary)
                        Text(formatFileSize(recording.fileSize))
                    }

                    if let frequency = recording.frequency {
                        GridRow {
                            Text("Frequency:")
                                .foregroundColor(.secondary)
                            Text(String(format: "%.6f MHz", frequency / 1_000_000))
                        }
                    }

                    if let sampleRate = recording.sampleRate {
                        GridRow {
                            Text("Sample Rate:")
                                .foregroundColor(.secondary)
                            Text(String(format: "%.3f MHz", Double(sampleRate) / 1_000_000))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            .padding()

            // Actions
            HStack {
                Button {
                    NSWorkspace.shared.open(recording.url)
                } label: {
                    Label("Open", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)

                Button {
                    NSWorkspace.shared.selectFile(recording.url.path, inFileViewerRootedAtPath: "")
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(role: .destructive) {
                    // Delete action
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
    }

    private func formatFileSize(_ size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case dateDescending = "Newest First"
    case dateAscending = "Oldest First"
    case nameAscending = "Name"
    case sizeDescending = "Largest First"

    var id: String { rawValue }
}

enum RecordingType: String, CaseIterable, Identifiable {
    case audio = "Audio"
    case iq = "IQ Data"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .audio: return "waveform"
        case .iq: return "waveform.path.ecg"
        }
    }

    var color: Color {
        switch self {
        case .audio: return .blue
        case .iq: return .purple
        }
    }
}

#Preview {
    RecordingsView()
        .environmentObject(AppState())
}
