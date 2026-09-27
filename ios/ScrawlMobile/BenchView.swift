import SpeechBench
import SwiftUI

struct BenchView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var bench = BenchModel()
    @State private var confirmingDelete = false

    var body: some View {
        List {
            Section {
                ForEach(BenchPrompts.all) { prompt in
                    promptRow(prompt)
                }
            } header: {
                Text("Record")
            } footer: {
                Text("Turn on the mic first. Tap a prompt, read it at your normal pace, then tap it again to stop.")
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
                Text("WhisperKit wins only with a word error rate 3 points lower and median latency at most twice Parakeet's. Use Wi-Fi.")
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
                    Text(prompt.text)
                        .foregroundStyle(.primary)
                    if let seconds = bench.clipSeconds[prompt.id] {
                        Text("Recorded, \(seconds, format: .number.precision(.fractionLength(1))) s")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .disabled(bench.running || (bench.recordingPromptID != nil && !recording))
    }

    private func resultsSection(_ report: BenchReport) -> some View {
        Section {
            ForEach(report.summaries, id: \.engine) { summary in
                let wer = summary.meanWER.formatted(.percent.precision(.fractionLength(1)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.engine)
                        .font(.headline)
                    Text("WER \(wer), p50 \(summary.medianLatencyMS) ms, worst \(summary.worstLatencyMS) ms")
                        .font(.callout.monospacedDigit())
                }
            }
            Text(verdictText(BenchVerdict.decide(report.summaries)))
                .font(.headline)
        } header: {
            Text("Results")
        } footer: {
            Text(report.createdAt, format: .dateTime)
        }
    }

    private func verdictText(_ verdict: BenchVerdict) -> String {
        switch verdict {
        case .keepParakeet: "Keep Parakeet."
        case .switchToWhisperKit: "Switch to WhisperKit."
        case .incomplete: "Incomplete: both engines must score the same clips."
        }
    }
}
