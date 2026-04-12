import SwiftUI

struct SchedulerView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var passScheduler: PassScheduler
    @EnvironmentObject var passCalculator: PassCalculator
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase

    @State private var selectedScheduledPass: ScheduledPass?
    @State private var showAutoScheduleSheet = false
    @State private var showManualScheduleSheet = false

    var body: some View {
        HSplitView {
            // Scheduled passes list
            VStack(spacing: 0) {
                HStack {
                    Text("Scheduled Recordings")
                        .font(.headline)

                    Spacer()

                    Button {
                        showManualScheduleSheet = true
                    } label: {
                        Label("Schedule Pass", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(passCalculator.passes.isEmpty)

                    Button {
                        showAutoScheduleSheet = true
                    } label: {
                        Label("Auto-Schedule", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.bordered)
                    .disabled(passCalculator.passes.isEmpty)
                }
                .padding()
                .sheet(isPresented: $showAutoScheduleSheet) {
                    AutoScheduleSheet(passScheduler: passScheduler, passCalculator: passCalculator, frequencyDatabase: frequencyDatabase)
                }
                .sheet(isPresented: $showManualScheduleSheet) {
                    ManualScheduleSheet(passScheduler: passScheduler, passCalculator: passCalculator, frequencyDatabase: frequencyDatabase)
                }

                Divider()

                if passScheduler.scheduledPasses.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No scheduled recordings")
                            .foregroundColor(.secondary)
                        Text("Schedule recordings from the Passes tab")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(passScheduler.scheduledPasses, selection: $selectedScheduledPass) { scheduled in
                        ScheduledPassRow(scheduledPass: scheduled)
                            .tag(scheduled)
                            .contextMenu {
                                Button("Remove") {
                                    passScheduler.removeScheduledPass(scheduled)
                                }
                            }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 400)

            // Schedule detail / upcoming timeline
            VStack(spacing: 0) {
                if let scheduled = selectedScheduledPass {
                    ScheduledPassDetailView(scheduledPass: scheduled)
                } else {
                    // Timeline view
                    UpcomingTimelineView()
                }
            }
            .frame(minWidth: 400)
        }
    }
}

struct ScheduledPassRow: View {
    let scheduledPass: ScheduledPass

    var statusColor: Color {
        switch scheduledPass.status {
        case .pending:
            return .blue
        case .inProgress:
            return .green
        case .completed:
            return .gray
        case .failed:
            return .red
        case .cancelled:
            return .orange
        }
    }

    var body: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 4) {
                Text(scheduledPass.pass.satelliteName)
                    .font(.headline)

                HStack {
                    Text(scheduledPass.pass.aos, format: .dateTime.month().day().hour().minute())
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text("•")
                        .foregroundColor(.secondary)

                    Text("Max El: \(String(format: "%.0f°", scheduledPass.pass.maxElevation))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Text(scheduledPass.status.rawValue)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.2))
                .foregroundColor(statusColor)
                .cornerRadius(4)
        }
        .padding(.vertical, 4)
    }
}

struct ScheduledPassDetailView: View {
    let scheduledPass: ScheduledPass
    @EnvironmentObject var passScheduler: PassScheduler
    @State private var showEditSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    VStack(alignment: .leading) {
                        Text(scheduledPass.pass.satelliteName)
                            .font(.title2)
                            .fontWeight(.semibold)
                        Text(scheduledPass.pass.aos, format: .dateTime)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Text(scheduledPass.status.rawValue)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.blue.opacity(0.2))
                        .foregroundColor(.blue)
                        .cornerRadius(4)
                }

                Divider()

                // Pass info
                GroupBox("Pass Details") {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                        GridRow {
                            Text("AOS:")
                                .foregroundColor(.secondary)
                            Text(scheduledPass.pass.aos, format: .dateTime.hour().minute().second())
                        }

                        GridRow {
                            Text("LOS:")
                                .foregroundColor(.secondary)
                            Text(scheduledPass.pass.los, format: .dateTime.hour().minute().second())
                        }

                        GridRow {
                            Text("Duration:")
                                .foregroundColor(.secondary)
                            Text(formatDuration(scheduledPass.pass.duration))
                        }

                        GridRow {
                            Text("Max Elevation:")
                                .foregroundColor(.secondary)
                            Text(String(format: "%.1f°", scheduledPass.pass.maxElevation))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }

                // Recording settings
                GroupBox("Recording Settings") {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                        GridRow {
                            Text("Start Before AOS:")
                                .foregroundColor(.secondary)
                            Text("\(scheduledPass.startBeforeAOS) seconds")
                        }

                        GridRow {
                            Text("End After LOS:")
                                .foregroundColor(.secondary)
                            Text("\(scheduledPass.endAfterLOS) seconds")
                        }

                        GridRow {
                            Text("Format:")
                                .foregroundColor(.secondary)
                            Text(scheduledPass.recordingFormat.rawValue)
                        }

                        if let freq = scheduledPass.frequency {
                            GridRow {
                                Text("Frequency:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.6f MHz", freq / 1_000_000))
                            }
                        }

                        GridRow {
                            Text("Doppler Correction:")
                                .foregroundColor(.secondary)
                            Text(scheduledPass.dopplerCorrection ? "Enabled" : "Disabled")
                        }

                        GridRow {
                            Text("Rotator Tracking:")
                                .foregroundColor(.secondary)
                            Text(scheduledPass.rotatorTracking ? "Enabled" : "Disabled")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }

                // Actions
                HStack {
                    if scheduledPass.status == .pending {
                        Button {
                            passScheduler.removeScheduledPass(scheduledPass)
                        } label: {
                            Label("Cancel", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)

                        Button {
                            showEditSheet = true
                        } label: {
                            Label("Edit", systemImage: "pencil")
                        }
                        .buttonStyle(.bordered)
                    }

                    Spacer()
                }
                .sheet(isPresented: $showEditSheet) {
                    EditScheduledPassSheet(scheduledPass: scheduledPass, passScheduler: passScheduler)
                }
            }
            .padding()
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}

struct UpcomingTimelineView: View {
    @EnvironmentObject var passScheduler: PassScheduler
    @EnvironmentObject var passCalculator: PassCalculator
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @State private var passToSchedule: Pass?

    var scheduledPassIds: Set<UUID> {
        Set(passScheduler.scheduledPasses.map { $0.pass.id })
    }

    var timelineItems: [TimelineItem] {
        var items: [TimelineItem] = []

        // Add scheduled recordings
        for scheduled in passScheduler.scheduledPasses where scheduled.status == .pending {
            items.append(TimelineItem(
                time: scheduled.pass.aos,
                title: scheduled.pass.satelliteName,
                subtitle: "Scheduled recording",
                type: .scheduled,
                duration: scheduled.pass.duration,
                pass: nil  // Already scheduled
            ))
        }

        // Add upcoming passes (that aren't scheduled)
        for pass in passCalculator.passes where !scheduledPassIds.contains(pass.id) {
            items.append(TimelineItem(
                time: pass.aos,
                title: pass.satelliteName,
                subtitle: String(format: "Max El: %.0f°", pass.maxElevation),
                type: .pass,
                duration: pass.duration,
                pass: pass  // Can be scheduled
            ))
        }

        return items.sorted { $0.time < $1.time }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Upcoming Timeline")
                    .font(.headline)
                Spacer()
                Text("Click a pass to schedule")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding()

            Divider()

            if timelineItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "clock")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                    Text("No upcoming events")
                        .foregroundColor(.secondary)
                    Text("Calculate passes in the Passes tab first")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(timelineItems) { item in
                            TimelineItemRow(item: item)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if let pass = item.pass {
                                        passToSchedule = pass
                                    }
                                }
                        }
                    }
                    .padding()
                }
            }
        }
        .sheet(item: $passToSchedule) { pass in
            QuickScheduleSheet(
                pass: pass,
                passScheduler: passScheduler,
                frequencyDatabase: frequencyDatabase
            )
        }
    }
}

struct TimelineItemRow: View {
    let item: TimelineItem

    var isClickable: Bool {
        item.pass != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Timeline indicator
            VStack {
                Circle()
                    .fill(item.type == .scheduled ? Color.green : Color.blue)
                    .frame(width: 12, height: 12)

                Rectangle()
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 2)
            }
            .frame(width: 12)

            // Content
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.time, format: .dateTime.hour().minute())
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if item.type == .scheduled {
                        Image(systemName: "record.circle")
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                Text(item.title)
                    .font(.headline)

                Text(item.subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)

                if let duration = item.duration {
                    Text("Duration: \(formatDuration(duration))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.bottom, 16)

            Spacer()

            // Schedule button for unscheduled passes
            if isClickable {
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .foregroundColor(.blue)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(isClickable ? Color.blue.opacity(0.05) : Color.clear)
        .cornerRadius(8)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}

struct TimelineItem: Identifiable {
    let id = UUID()
    let time: Date
    let title: String
    let subtitle: String
    let type: TimelineItemType
    let duration: TimeInterval?
    let pass: Pass?  // The actual pass (nil if already scheduled)
}

enum TimelineItemType {
    case scheduled
    case pass
}

// MARK: - Manual Schedule Sheet

struct ManualScheduleSheet: View {
    @ObservedObject var passScheduler: PassScheduler
    @ObservedObject var passCalculator: PassCalculator
    @ObservedObject var frequencyDatabase: FrequencyDatabase
    @Environment(\.dismiss) var dismiss

    @State private var selectedPasses: Set<UUID> = []
    @State private var filterSatellite: String = ""
    @State private var minimumElevation: Double = 0

    var scheduledIds: Set<UUID> {
        Set(passScheduler.scheduledPasses.map { $0.pass.id })
    }

    var availablePasses: [Pass] {
        passCalculator.passes
            .filter { !scheduledIds.contains($0.id) }
            .filter { $0.aos > Date() }
            .filter { $0.maxElevation >= minimumElevation }
            .filter { filterSatellite.isEmpty || $0.satelliteName.localizedCaseInsensitiveContains(filterSatellite) }
            .sorted { $0.aos < $1.aos }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Schedule Passes")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(spacing: 12) {
                // Filters
                HStack {
                    TextField("Filter by satellite name", text: $filterSatellite)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Text("Min El:")
                        Slider(value: $minimumElevation, in: 0...60, step: 5)
                            .frame(width: 80)
                        Text("\(Int(minimumElevation))°")
                            .monospacedDigit()
                            .frame(width: 30)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)

                // Pass list
                if availablePasses.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "satellite")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No passes available")
                            .foregroundColor(.secondary)
                        Text("Calculate passes in the Passes tab first")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(availablePasses, selection: $selectedPasses) { pass in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(pass.satelliteName)
                                    .font(.headline)

                                HStack(spacing: 16) {
                                    Text(pass.aos, format: .dateTime.month().day().hour().minute())
                                        .font(.caption)

                                    Text(String(format: "Max El: %.0f°", pass.maxElevation))
                                        .font(.caption)

                                    Text(formatDuration(pass.duration))
                                        .font(.caption)
                                }
                                .foregroundColor(.secondary)
                            }

                            Spacer()

                            PassQualityBadge(elevation: pass.maxElevation)
                        }
                        .padding(.vertical, 4)
                        .tag(pass.id)
                    }
                    .listStyle(.inset)
                }

                Divider()

                // Actions
                HStack {
                    Text("\(selectedPasses.count) pass\(selectedPasses.count == 1 ? "" : "es") selected")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Spacer()

                    Button("Select All") {
                        selectedPasses = Set(availablePasses.map { $0.id })
                    }
                    .buttonStyle(.bordered)
                    .disabled(availablePasses.isEmpty)

                    Button("Schedule Selected") {
                        scheduleSelected()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedPasses.isEmpty)
                }
                .padding()
            }
        }
        .frame(width: 550, height: 500)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        return "\(minutes) min"
    }

    private func scheduleSelected() {
        for passId in selectedPasses {
            guard let pass = availablePasses.first(where: { $0.id == passId }) else { continue }

            // Try to find a frequency for this satellite
            let frequencies = frequencyDatabase.frequencies(for: String(pass.satelliteName))
            let downlinkFreq = frequencies.first { !$0.isUplink }?.frequency

            passScheduler.scheduleRecording(for: pass, frequency: downlinkFreq)
        }
    }
}

// MARK: - Quick Schedule Sheet (for single pass from timeline)

struct QuickScheduleSheet: View {
    let pass: Pass
    @ObservedObject var passScheduler: PassScheduler
    @ObservedObject var frequencyDatabase: FrequencyDatabase
    @Environment(\.dismiss) var dismiss

    @State private var startBeforeAOS: Int = 30
    @State private var endAfterLOS: Int = 30
    @State private var recordingFormat: RecordingFormat = .wav
    @State private var dopplerCorrection: Bool = true
    @State private var rotatorTracking: Bool = true
    @State private var selectedFrequency: SatelliteFrequency?

    var frequencies: [SatelliteFrequency] {
        frequencyDatabase.frequencies(for: String(pass.satelliteName))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Schedule Recording")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                // Pass info
                GroupBox("Pass Details") {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                        GridRow {
                            Text("Satellite:")
                                .foregroundColor(.secondary)
                            Text(pass.satelliteName)
                                .font(.headline)
                        }

                        GridRow {
                            Text("AOS:")
                                .foregroundColor(.secondary)
                            Text(pass.aos, format: .dateTime.month().day().hour().minute().second())
                        }

                        GridRow {
                            Text("Max Elevation:")
                                .foregroundColor(.secondary)
                            HStack {
                                Text(String(format: "%.1f°", pass.maxElevation))
                                PassQualityBadge(elevation: pass.maxElevation)
                            }
                        }

                        GridRow {
                            Text("Duration:")
                                .foregroundColor(.secondary)
                            Text(formatDuration(pass.duration))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }

                // Frequency selection
                if !frequencies.isEmpty {
                    GroupBox("Frequency") {
                        Picker("Select frequency", selection: $selectedFrequency) {
                            Text("None").tag(nil as SatelliteFrequency?)
                            ForEach(frequencies) { freq in
                                HStack {
                                    Text(freq.description)
                                    Text(String(format: "%.3f MHz", freq.frequency / 1_000_000))
                                }
                                .tag(freq as SatelliteFrequency?)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(.vertical, 4)
                    }
                }

                // Recording settings
                GroupBox("Recording Settings") {
                    VStack(spacing: 12) {
                        HStack {
                            Text("Start before AOS:")
                            Spacer()
                            Stepper("\(startBeforeAOS) sec", value: $startBeforeAOS, in: 0...120, step: 10)
                        }

                        HStack {
                            Text("End after LOS:")
                            Spacer()
                            Stepper("\(endAfterLOS) sec", value: $endAfterLOS, in: 0...120, step: 10)
                        }

                        HStack {
                            Text("Format:")
                            Spacer()
                            Picker("", selection: $recordingFormat) {
                                ForEach(RecordingFormat.allCases) { format in
                                    Text(format.rawValue).tag(format)
                                }
                            }
                            .frame(width: 100)
                        }

                        Toggle("Doppler correction", isOn: $dopplerCorrection)
                        Toggle("Rotator tracking", isOn: $rotatorTracking)
                    }
                    .padding(.vertical, 4)
                }

                Spacer()

                HStack {
                    Spacer()
                    Button("Schedule Recording") {
                        schedulePass()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .frame(width: 450, height: 500)
        .onAppear {
            // Pre-select the first downlink frequency
            selectedFrequency = frequencies.first { !$0.isUplink }
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }

    private func schedulePass() {
        var scheduled = ScheduledPass(
            pass: pass,
            frequency: selectedFrequency?.frequency
        )
        scheduled.startBeforeAOS = startBeforeAOS
        scheduled.endAfterLOS = endAfterLOS
        scheduled.recordingFormat = recordingFormat
        scheduled.dopplerCorrection = dopplerCorrection
        scheduled.rotatorTracking = rotatorTracking

        passScheduler.scheduledPasses.append(scheduled)
        passScheduler.scheduledPasses.sort { $0.pass.aos < $1.pass.aos }
    }
}

// MARK: - Auto Schedule Sheet

struct AutoScheduleSheet: View {
    @ObservedObject var passScheduler: PassScheduler
    @ObservedObject var passCalculator: PassCalculator
    @ObservedObject var frequencyDatabase: FrequencyDatabase
    @Environment(\.dismiss) var dismiss

    @State private var minimumElevation: Double = 30
    @State private var maxPassesToSchedule: Int = 5
    @State private var scheduleAll: Bool = false

    var eligiblePasses: [Pass] {
        let scheduledIds = Set(passScheduler.scheduledPasses.map { $0.pass.id })
        return passCalculator.passes
            .filter { $0.maxElevation >= minimumElevation }
            .filter { !scheduledIds.contains($0.id) }
            .filter { $0.aos > Date() }
            .sorted { $0.aos < $1.aos }
    }

    var passesToSchedule: [Pass] {
        if scheduleAll {
            return eligiblePasses
        } else {
            return Array(eligiblePasses.prefix(maxPassesToSchedule))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Auto-Schedule Recordings")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Criteria") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Minimum Elevation:")
                            Slider(value: $minimumElevation, in: 10...80, step: 5)
                            Text("\(Int(minimumElevation))°")
                                .monospacedDigit()
                                .frame(width: 40)
                        }

                        HStack {
                            Toggle("Schedule all matching passes", isOn: $scheduleAll)
                        }

                        if !scheduleAll {
                            HStack {
                                Text("Maximum passes:")
                                Stepper("\(maxPassesToSchedule)", value: $maxPassesToSchedule, in: 1...20)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                GroupBox("Passes to Schedule (\(passesToSchedule.count))") {
                    if passesToSchedule.isEmpty {
                        Text("No eligible passes found")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding()
                    } else {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(passesToSchedule) { pass in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(pass.satelliteName)
                                                .font(.headline)
                                            Text(pass.aos, format: .dateTime.month().day().hour().minute())
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        Text(String(format: "%.0f°", pass.maxElevation))
                                            .font(.caption)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(passQualityColor(pass.maxElevation).opacity(0.2))
                                            .foregroundColor(passQualityColor(pass.maxElevation))
                                            .cornerRadius(4)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .frame(maxHeight: 200)
                    }
                }

                Spacer()

                HStack {
                    Spacer()
                    Button("Schedule \(passesToSchedule.count) Pass\(passesToSchedule.count == 1 ? "" : "es")") {
                        scheduleSelected()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(passesToSchedule.isEmpty)
                }
            }
            .padding()
        }
        .frame(width: 450, height: 500)
    }

    private func passQualityColor(_ elevation: Double) -> Color {
        if elevation >= 60 { return .green }
        if elevation >= 40 { return .blue }
        if elevation >= 20 { return .yellow }
        return .gray
    }

    private func scheduleSelected() {
        for pass in passesToSchedule {
            // Try to find a frequency for this satellite
            let frequencies = frequencyDatabase.frequencies(for: String(pass.satelliteName))
            let downlinkFreq = frequencies.first { !$0.isUplink }?.frequency

            passScheduler.scheduleRecording(for: pass, frequency: downlinkFreq)
        }
    }
}

// MARK: - Edit Scheduled Pass Sheet

struct EditScheduledPassSheet: View {
    let scheduledPass: ScheduledPass
    @ObservedObject var passScheduler: PassScheduler
    @Environment(\.dismiss) var dismiss

    @State private var startBeforeAOS: Int
    @State private var endAfterLOS: Int
    @State private var recordingFormat: RecordingFormat
    @State private var dopplerCorrection: Bool
    @State private var rotatorTracking: Bool
    @State private var frequencyString: String

    init(scheduledPass: ScheduledPass, passScheduler: PassScheduler) {
        self.scheduledPass = scheduledPass
        self.passScheduler = passScheduler

        _startBeforeAOS = State(initialValue: scheduledPass.startBeforeAOS)
        _endAfterLOS = State(initialValue: scheduledPass.endAfterLOS)
        _recordingFormat = State(initialValue: scheduledPass.recordingFormat)
        _dopplerCorrection = State(initialValue: scheduledPass.dopplerCorrection)
        _rotatorTracking = State(initialValue: scheduledPass.rotatorTracking)

        if let freq = scheduledPass.frequency {
            _frequencyString = State(initialValue: String(format: "%.6f", freq / 1_000_000))
        } else {
            _frequencyString = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Edit Scheduled Recording")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                // Pass info (read-only)
                GroupBox("Pass") {
                    HStack {
                        Text(scheduledPass.pass.satelliteName)
                            .font(.headline)
                        Spacer()
                        Text(scheduledPass.pass.aos, format: .dateTime.month().day().hour().minute())
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                // Timing settings
                GroupBox("Timing") {
                    VStack(spacing: 12) {
                        HStack {
                            Text("Start before AOS:")
                            Spacer()
                            Stepper("\(startBeforeAOS) sec", value: $startBeforeAOS, in: 0...120, step: 10)
                        }

                        HStack {
                            Text("End after LOS:")
                            Spacer()
                            Stepper("\(endAfterLOS) sec", value: $endAfterLOS, in: 0...120, step: 10)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Recording settings
                GroupBox("Recording") {
                    VStack(spacing: 12) {
                        HStack {
                            Text("Format:")
                            Spacer()
                            Picker("", selection: $recordingFormat) {
                                ForEach(RecordingFormat.allCases) { format in
                                    Text(format.rawValue).tag(format)
                                }
                            }
                            .frame(width: 120)
                        }

                        HStack {
                            Text("Frequency (MHz):")
                            Spacer()
                            TextField("145.800000", text: $frequencyString)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Tracking options
                GroupBox("Tracking") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Doppler correction", isOn: $dopplerCorrection)
                        Toggle("Rotator tracking", isOn: $rotatorTracking)
                    }
                    .padding(.vertical, 4)
                }

                Spacer()

                HStack {
                    Spacer()
                    Button("Save Changes") {
                        saveChanges()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .frame(width: 400, height: 450)
    }

    private func saveChanges() {
        var updated = scheduledPass
        updated.startBeforeAOS = startBeforeAOS
        updated.endAfterLOS = endAfterLOS
        updated.recordingFormat = recordingFormat
        updated.dopplerCorrection = dopplerCorrection
        updated.rotatorTracking = rotatorTracking

        if let freqMHz = Double(frequencyString) {
            updated.frequency = freqMHz * 1_000_000
        }

        passScheduler.updateScheduledPass(updated)
    }
}

#Preview {
    SchedulerView()
        .environmentObject(AppState())
        .environmentObject(PassScheduler())
        .environmentObject(PassCalculator())
        .environmentObject(FrequencyDatabase())
}
