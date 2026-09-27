import os
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO

import gate_report

# A crash an hour before the soak, then one short clip, one long clip, and one silent clip.
# 0.800000011920929 is 0.8 as a Swift Float widened to Double, which is what the app logs.
SOAK = """
{"event":"diedWhileArmed","t":"2026-10-01T14:00:00.000Z"}
{"event":"launched","t":"2026-10-01T15:00:00.000Z"}
{"event":"armRequested","source":"keyboard","t":"2026-10-01T15:00:01.000Z"}
{"event":"armed","t":"2026-10-01T15:00:01.500Z"}
{"appState":"active","battery":0.800000011920929,"event":"phase","phase":"armed","t":"2026-10-01T15:00:01.600Z"}
{"appState":"background","battery":0.800000011920929,"event":"phase","phase":"capturing","t":"2026-10-01T15:00:04.100Z"}
{"droppedBuffers":0,"event":"captureEnded","seconds":4.2,"t":"2026-10-01T15:00:08.300Z"}
{"appState":"background","battery":0.800000011920929,"event":"phase","phase":"transcribing","t":"2026-10-01T15:00:08.310Z"}
{"event":"transcribed","latencyMS":700,"seconds":4.2,"t":"2026-10-01T15:00:09.010Z","words":9}
{"appState":"background","battery":0.800000011920929,"event":"phase","phase":"armed","t":"2026-10-01T15:00:09.110Z"}
{"appState":"background","battery":0.75,"event":"phase","phase":"capturing","t":"2026-10-01T15:02:00.000Z"}
{"droppedBuffers":0,"event":"captureEnded","seconds":25.0,"t":"2026-10-01T15:02:25.000Z"}
{"appState":"background","battery":0.75,"event":"phase","phase":"transcribing","t":"2026-10-01T15:02:25.000Z"}
{"event":"transcribed","latencyMS":1900,"seconds":25.0,"t":"2026-10-01T15:02:26.900Z","words":61}
{"appState":"background","battery":0.75,"event":"phase","phase":"armed","t":"2026-10-01T15:02:27.000Z"}
{"appState":"background","battery":0.75,"event":"phase","phase":"capturing","t":"2026-10-01T15:04:00.000Z"}
{"droppedBuffers":0,"event":"captureEnded","seconds":1.0,"t":"2026-10-01T15:04:01.000Z"}
{"appState":"background","battery":0.75,"event":"phase","phase":"transcribing","t":"2026-10-01T15:04:01.000Z"}
{"event":"noSpeech","seconds":1.0,"t":"2026-10-01T15:04:01.200Z"}
{"appState":"background","battery":0.75,"event":"phase","phase":"armed","t":"2026-10-01T15:04:01.300Z"}
"""

SINCE = gate_report.parse_time("2026-10-01T15:00:00Z")


def events(text=SOAK, since=SINCE):
    return gate_report.load(text.strip().splitlines(), since)


def results(text=SOAK, since=SINCE):
    return {name: result for name, _, _, result in gate_report.evaluate(events(text, since))}


class GateReportTests(unittest.TestCase):
    def test_release_to_text_skips_clips_with_no_speech(self):
        samples = gate_report.release_to_text(events())
        self.assertEqual([(seconds, round(ms)) for seconds, ms in samples], [(4.2, 800), (25.0, 2000)])

    def test_handoff_runs_from_arm_request_to_recording(self):
        self.assertEqual(gate_report.handoff_seconds(events()), [3.1])

    def test_handoff_resets_when_the_mic_turns_off(self):
        text = """
{"event":"armRequested","source":"keyboard","t":"2026-10-01T15:00:00.000Z"}
{"appState":"active","battery":0.8,"event":"phase","phase":"idle","t":"2026-10-01T15:03:00.000Z"}
{"appState":"background","battery":0.8,"event":"phase","phase":"capturing","t":"2026-10-01T15:05:00.000Z"}
"""
        self.assertEqual(gate_report.handoff_seconds(events(text)), [])

    def test_battery_drop_rounds_to_whole_points(self):
        self.assertEqual(gate_report.battery_drop(events()), 5)

    def test_clean_soak_passes_every_gated_check(self):
        self.assertNotIn("FAIL", results().values())

    def test_since_excludes_the_earlier_crash(self):
        self.assertEqual(results(since=None)["died while armed"], "FAIL")

    def test_failures_and_missing_long_clips_fail(self):
        text = SOAK.replace('"event":"noSpeech"', '"event":"transcriptionFailed"').replace(
            '"seconds":25.0', '"seconds":12.0'
        )
        checks = results(text)
        self.assertEqual(checks["transcription failures"], "FAIL")
        self.assertEqual(checks["release-to-text p50, clips 20-40 s"], "FAIL")

    def test_no_background_transcription_fails(self):
        checks = results(SOAK.replace('"appState":"background"', '"appState":"active"'))
        self.assertEqual(checks["background transcriptions"], "FAIL")

    def test_main_exit_code_follows_the_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "diagnostics.jsonl")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(SOAK)
            with redirect_stdout(StringIO()) as output:
                self.assertEqual(gate_report.main([path, "--since", "2026-10-01T15:00:00Z"]), 0)
                self.assertEqual(gate_report.main([path]), 1)
        self.assertIn("PASS  died while armed", output.getvalue())


if __name__ == "__main__":
    unittest.main()
