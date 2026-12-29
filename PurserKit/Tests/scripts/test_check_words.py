"""Tests of scripts/lib/check_words.py: which texts a person can read, and which words are retired."""

import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts" / "lib"))

import check_words  # noqa: E402


def swift(code: str) -> list[str]:
    return [text for _, text in check_words.swift_texts(code)]


class Words(unittest.TestCase):
    def test_retired_words_are_found_in_every_form(self):
        for text in [
            "Merge",
            "Unmerge…",
            "Merged",
            "Merge Split Entries…",
            "you merge the two",
            "Merging makes it the record",
            "Bank rows",
            "waiting for its bank row",
            "until the bank's row matches it",
            "until the bank’s row matches it",
            "The bank's own row",
            "A bank-sync row with no category",
            "feed rows",
        ]:
            with self.subTest(text):
                self.assertTrue(check_words.retired(text))

    def test_names_and_other_rows_stay(self):
        for text in [
            "/merges/…",
            "merge_id",
            "merge.created",
            "account.merge",
            "merge:…",
            "Merge All Windows",
            "Alternating rows",
            "Bank transactions on this account",
            "An emerging market",
        ]:
            with self.subTest(text):
                self.assertFalse(check_words.retired(text))

    def test_swift_texts_are_read_and_code_is_not(self):
        code = '''
        /// Unmerge, a bank row
        let merge = "Undo Match"  // "bank row"
        /* "Merge" /* nested */ "Merged" */
        '''
        self.assertEqual(swift(code), ["Undo Match"])

    def test_a_sentence_over_several_lines_is_one_text(self):
        code = 'let help =\n    "waits for its bank "\n    // why\n    + "row, and \\(name) "\n    + #"a "raw" end"#'
        self.assertEqual(swift(code), ['waits for its bank row, and … a "raw" end'])
        self.assertEqual(swift('"""\n  its bank \\\n  row\n  """'), ["its bank row"])

    def test_the_texts_inside_an_interpolation_are_read(self):
        code = 'let words = "Matched to \\(count == 1 ? "a bank row" : name(")")) here"'
        self.assertEqual(swift(code), ["Matched to … here", "a bank row", ")"])
        self.assertEqual(swift(r'"a \"quoted\" \u{201C}word\u{201D}"'), ['a "quoted" “word”'])

    def test_the_two_forms_of_a_counted_word_are_a_text(self):
        found = check_words.problems(
            Path("Words.swift"), '\nvalues.count(\n    count, "merge", "merges")'
        )
        self.assertEqual(len(found), 1)
        self.assertTrue(found[0].startswith("Words.swift:3: error: "), found[0])

    def test_help_pages_count_with_their_keywords(self):
        page = '<p>First</p>\n<meta name="keywords" content="link, unmerge">\n<li><b>Un</b>merge it</li>'
        found = check_words.problems(Path("page.html"), page)
        self.assertEqual([line.split(": ")[0] for line in found], ["page.html:2", "page.html:3"])

    def test_answers_count_by_their_values(self):
        answer = '{"merge_id": "merge",\n "Merge it": "a",\n "title": "Split entries to merge"}'
        found = check_words.problems(Path("a.json"), answer)
        self.assertEqual(len(found), 1)
        self.assertTrue(found[0].startswith("a.json:3: error: "), found[0])

    def test_a_folder_without_texts_is_an_error(self):
        with tempfile.TemporaryDirectory() as root:
            (Path(root) / "App").mkdir()
            self.assertEqual(
                check_words.check(Path(root), [Path("App")]), ["App:1: error: no text to check"]
            )
            (Path(root) / "App/Page.swift").write_text('let title = "Unmerge?"', encoding="utf-8")
            self.assertEqual(len(check_words.check(Path(root), [Path("App")])), 1)


if __name__ == "__main__":
    unittest.main()
