import SpeechBench
import SwiftUI

struct BenchView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var bench = BenchModel()
    @State private var confirmingDelete = false

    var body: some View {
        List {
            Section {
                Text("Turn on the mic first. Tap a prompt, read it at your normal pace, then tap it again to stop.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Record \(bench.clipSeconds.count) of \(BenchPrompts.all.count)")
            }

            ForEach(BenchCategory.allCases, id: \.self) { category in
                Section {
                    ForEach(BenchPrompts.all.filter { $0.category == category }) { prompt in
                        promptRow(prompt)
                    }
                } header: {
                    Text(category.title)
                } footer: {
                    if let note = category.recordingNote {
                        Text(note)
                    }
                }
            }

            Section {
                Button(bench.running ? "Running…" : "Run bake-off") {
                    Task { await bench.run(using: model) }
                }
                .disabled(bench.running || bench.recordingPromptID != nil || bench.clipSeconds.isEmpty)
                if let status = bench.status {
                    Text(status)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(
                    "Runs Parakeet, then Apple's on-device recognizer as the baseline, then WhisperKit. WhisperKit wins only with "
                        + "a word error rate 3 points lower and median latency at most twice Parakeet's. Use Wi-Fi."
                )
            }

            if let report = bench.report {
                resultsSection(report)
            }

            Section {
                Button("Delete clips", role: .destructive) {
                    confirmingDelete = true
                }
                .disabled(bench.running || bench.clipSeconds.isEmpty)
            }
        }
        .navigationTitle("Bake-off")
        .confirmationDialog("Delete all recorded clips?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete clips", role: .destructive) {
                bench.deleteClips()
            }
        }
        .onDisappear {
            bench.cancelRecording(using: model)
        }
    }

    private func promptRow(_ prompt: BenchPrompt) -> some View {
        let recording = bench.recordingPromptID == prompt.id
        return Button {
            bench.toggleRecording(prompt, using: model)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: recording ? "stop.circle.fill" : "mic.circle")
                    .foregroundStyle(recording ? Color.red : Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    // Color.primary, not .primary: inside a Button label .primary resolves to the tint.
                    Text(prompt.text)
                        .foregroundStyle(Color.primary)
                    if let seconds = bench.clipSeconds[prompt.id] {
                        Text("Recorded, \(seconds, format: .number.precision(.fractionLength(1))) s")
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .disabled(bench.running || (bench.recordingPromptID != nil && !recording))
    }

    private func resultsSection(_ report: BenchReport) -> some View {
        Section {
            ForEach(report.summaries, id: \.engine) { summary in
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.engine)
                        .font(.headline)
                    Text("WER \(percent(summary.meanWER)), p50 \(summary.medianLatencyMS) ms, worst \(summary.worstLatencyMS) ms")
                        .font(.callout.monospacedDigit())
                }
            }
            if let lead = BenchBaseline.parakeetLead(report.summaries) {
                Text(baselineText(lead))
            }
            Text(verdictText(BenchVerdict.decide(report.summaries)))
                .font(.headline)
            if !report.categories.isEmpty {
                categoryGrid(report)
            }
        } header: {
            Text("Results")
        } footer: {
            Text(report.createdAt, format: .dateTime)
        }
    }

    /// Word error rate per category, one column per engine.
    private func categoryGrid(_ report: BenchReport) -> some View {
        let engines = report.summaries.map(\.engine)
        let categories = BenchCategory.allCases.filter { category in report.categories.contains { $0.category == category } }
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("WER by category")
                ForEach(engines, id: \.self) { engine in
                    Text(shortName(engine))
                        .gridColumnAlignment(.trailing)
                }
            }
            .font(.caption.bold())
            ForEach(categories, id: \.self) { category in
                GridRow {
                    Text(category.title)
                    ForEach(engines, id: \.self) { engine in
                        let summary = report.categories.first { $0.category == category && $0.engine == engine }
                        Text(summary.map { percent($0.meanWER) } ?? "-")
                    }
                }
                .font(.callout.monospacedDigit())
            }
        }
    }

    private func baselineText(_ lead: Double) -> String {
        let points = abs(lead * 100).formatted(.number.precision(.fractionLength(1)))
        return lead >= 0
            ? "Parakeet makes \(points) points fewer errors than Apple's recognizer."
            : "Apple's recognizer makes \(points) points fewer errors than Parakeet."
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)))
    }

    /// "whisperkit/openai_whisper-large-v3" reads as "WhisperKit" in the narrow grid columns.
    private func shortName(_ engine: String) -> String {
        if engine.hasPrefix("parakeet") { return "Parakeet" }
        if engine.hasPrefix("apple") { return "Apple" }
        if engine.hasPrefix("whisperkit") { return "WhisperKit" }
        return engine
    }

    private func verdictText(_ verdict: BenchVerdict) -> String {
        switch verdict {
        case .keepParakeet: "Keep Parakeet."
        case .switchToWhisperKit: "Switch to WhisperKit."
        case .incomplete: "No verdict: Parakeet and WhisperKit must both score the same clips."
        }
    }
}
