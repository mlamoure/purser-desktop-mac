"""Tests of scripts/lib/check_sessions.py: where a network connection may be made."""

import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts" / "lib"))

import check_sessions  # noqa: E402

FILE = Path("App/Purser/Page.swift")


class Sessions(unittest.TestCase):
    def test_every_way_to_make_a_connection_is_found_with_its_line(self):
        for line in [
            "let session = URLSession(configuration: settings)",
            "let session = URLSession.init(configuration: settings)",
            "let (data, _) = try await URLSession.shared.data(from: url)",
            'let page = "https://a.example.com"; URLSession.shared.dataTask(with: url)',
            "let session: URLSession = .shared",
            "func load(with session: URLSession = .shared) {}",
            "func session() -> URLSession { .shared }",
            "typealias Session = URLSession",
            "let settings = URLSessionConfiguration.ephemeral",
            "let probe = NWConnection(host: host, port: port, using: .tcp)",
            "let probe: NWConnection = .init(to: endpoint, using: .tcp)",
            "let view = WKWebView(frame: .zero)",
            "final class Page: WKWebView {}",
            "import WebKit",
            "AsyncImage(url: logo)",
        ]:
            with self.subTest(line):
                found = check_sessions.problems(FILE, f"import Foundation\n{line}\n")
                self.assertEqual(len(found), 1)
                self.assertTrue(found[0].startswith(f"{FILE}:2: error: "), found[0])

    def found(self, path: str, text: str) -> list[str]:
        return check_sessions.problems(Path(path), text)

    def test_what_connects_without_naming_a_session_is_found(self):
        for line in [
            "import OpenAPIURLSession",
            "let client = Client(serverURL: url, transport: URLSessionTransport())",
            "let task: URLSessionWebSocketTask",
            "for try await line in url.lines {}",
            "let lines = serverURL.lines",
            "let lines = URL(string: address)!.lines",
            "for try await byte in address.resourceBytes {}",
            "let stream = CFReadStreamCreateForHTTPRequest(nil, request)",
            "let player = AVPlayer(playerItem: item)",
            "let asset = AVURLAsset(url: url)",
            "let text = NSAttributedString(html: data, documentAttributes: nil)",
        ]:
            with self.subTest(line):
                self.assertEqual(len(self.found(str(FILE), line)), 1)

    def test_a_loader_needs_the_marker_for_a_local_file(self):
        for line in [
            "let data = try Data(contentsOf: url)",
            "let text = try String(contentsOf: url, encoding: .utf8)",
            "let image = NSImage(contentsOf: url)",
            "let parser = XMLParser(contentsOf: url)",
            "let data: Data = try .init(contentsOf: url)",
            "let text = try NSAttributedString(url: url, options: [:], documentAttributes: nil)",
            "let source = CGImageSourceCreateWithURL(url as CFURL, nil)",
            "let image = NSImage(byReferencing: url)",
        ]:
            with self.subTest(line):
                found = self.found(str(FILE), line)
                self.assertEqual(len(found), 1)
                self.assertIn(check_sessions.MARKER, found[0])
                self.assertEqual(self.found(str(FILE), f"{line}  {check_sessions.MARKER}"), [])

    def test_a_loader_over_several_lines(self):
        text = "\nlet data = try Data(\n    contentsOf: file, options: .mappedIfSafe{})\n"
        self.assertTrue(self.found(str(FILE), text.format(""))[0].startswith(f"{FILE}:2: "))
        marked = "\nlet data = try Data(\n    contentsOf: file)  // local file\n"
        self.assertEqual(self.found(str(FILE), marked), [])

    def test_the_marker_excuses_nothing_else(self):
        for line in ["URLSession.shared.dataTask(with: url)", "import WebKit", "AVPlayer(url: url)"]:
            with self.subTest(line):
                marked = f"{line}  {check_sessions.MARKER}"
                self.assertGreater(len(self.found(str(FILE), marked)), 0)

    def test_a_session_or_connection_is_handed_in_only_where_it_must_be(self):
        folder = "Sources/PurserKit"
        session = "func load(with session: URLSession) {}"
        connection = "func answer(_ connection: NWConnection) {}"
        for path, line, count in [
            (f"{folder}/Connect/TrustEvaluator.swift", session, 0),
            (f"{folder}/Auth/LoopbackListener.swift", connection, 0),
            (f"{folder}/Connect/TrustEvaluator.swift", connection, 1),
            (f"{folder}/Auth/LoopbackListener.swift", session, 1),
            (f"{folder}/Auth/Grant.swift", session, 1),
            (str(FILE), connection, 1),
            (f"{folder}/Connect/TrustEvaluator.swift", "load(with: URLSession.shared)", 1),
            (f"{folder}/Auth/LoopbackListener.swift", "answer(NWConnection(to: end, using: .tcp))", 1),
        ]:
            with self.subTest(f"{path}: {line}"):
                self.assertEqual(len(self.found(path, line)), count)

    def test_what_only_looks_like_it_is_fine(self):
        for line in [
            "/// Not URLSession.shared, which checks nothing.",
            "// Data(contentsOf: url)",
            "let listener = try NWListener(using: parameters)",
            "names.append(contentsOf: others)",
            "names.insert(contentsOf: others, at: 0)",
            "var message = URLRequest(url: address)",
            "let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)",
            "self.lines = lines",
            "for line in rule.lines {}",
            "let first = text.split(separator: ' ').first",
            "NSApplication.shared.delegate = delegate",
        ]:
            with self.subTest(line):
                self.assertEqual(self.found(str(FILE), line), [])

    def repository(self, files: dict[str, str], *folders: str) -> list[str]:
        with tempfile.TemporaryDirectory() as folder:
            for name, text in files.items():
                file = Path(folder) / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(text, encoding="utf-8")
            return check_sessions.check(Path(folder), [Path(name) for name in folders] or None)

    def test_only_the_one_file_and_test_support_are_exempt(self):
        maker = "let session = URLSession.shared\n"
        only = str(check_sessions.ONLY)
        self.assertEqual(
            self.repository({only: maker, "Tests/A.swift": maker}),
            [],
        )
        found = self.repository(
            {only: maker, "Sources/A.swift": maker, "Sources/Other/ServerConnection.swift": maker}
        )
        self.assertEqual(
            [problem.split(": error")[0] for problem in found],
            ["Sources/A.swift:1", "Sources/Other/ServerConnection.swift:1"],
        )

    def test_a_renamed_file_fails(self):
        self.assertEqual(len(self.repository({"Sources/A.swift": ""})), 1)

    def test_an_app_has_no_file_that_may_connect(self):
        maker = "let session = URLSession.shared\n"
        name = check_sessions.ONLY.name
        found = self.repository({f"App/{name}": maker, "App/B.swift": "", "Other/C.swift": maker}, "App")
        self.assertEqual([problem.split(": error")[0] for problem in found], [f"App/{name}:1"])

    def test_a_folder_without_swift_fails(self):
        self.assertEqual(len(self.repository({"App/A.swift": ""}, "App", "Gone")), 1)


if __name__ == "__main__":
    unittest.main()
