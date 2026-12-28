import contextlib
import glob
import io
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import store_text as st

HERE = os.path.dirname(os.path.abspath(__file__))


class RefusedTest(unittest.TestCase):
    def chars(self, text):
        return [char for _, _, char in st.refused(text)]

    def test_the_trigram_apple_refused_in_1_37_0_is_refused(self):
        self.assertEqual(self.chars("- On an iPhone, ☰ at the top of Notes"), ["☰"])

    def test_key_symbols_arrows_and_emoji_are_refused(self):
        for text in ("Press ⌘K", "⇧⌘S", "Tap → Done", "New ✨", "Kapy 🦫", "✓ done"):
            self.assertTrue(self.chars(text), text)

    def test_emoji_joiners_modifiers_and_variation_selectors_are_refused(self):
        self.assertEqual(self.chars("a\u200db"), ["\u200d"])
        self.assertEqual(self.chars("ok\ufe0f"), ["\ufe0f"])
        self.assertEqual(self.chars("x\U0001F3FD"), ["\U0001F3FD"])

    def test_characters_that_print_as_nothing_are_refused(self):
        self.assertEqual(self.chars("\ufeffFolders are now notebooks."), ["\ufeff"])
        self.assertEqual(self.chars("note\u200bbooks"), ["\u200b"])
        self.assertEqual(self.chars("a\u200cb\u200ec\u2060d\U000E0041"),
                         ["\u200c", "\u200e", "\u2060", "\U000E0041"])

    def test_a_byte_order_mark_is_named_at_the_start_of_the_file(self):
        self.assertEqual(st.refused("\ufeffLine one\nLine two"), [(1, 1, "\ufeff")])

    def test_private_use_unassigned_and_control_characters_are_refused(self):
        self.assertEqual(self.chars("a\ue000b"), ["\ue000"])
        self.assertEqual(self.chars("a\u0378b"), ["\u0378"])
        self.assertEqual(self.chars("a\x07b"), ["\x07"])

    def test_what_earlier_releases_sent_is_allowed(self):
        text = ("Kapy Notes’ “new” look… • notebooks – and more — é, ñ, ü, ß, 日本\n"
                "\tTabs and newlines\r\n© Kapybara ™ ® 20° 1920 × 1080 ÷ 2 − 1 ± 3")
        self.assertEqual(st.refused(text), [])

    def test_each_refusal_names_its_line_and_column(self):
        self.assertEqual(st.refused("one\ntwo ☰ three\n⌘"), [(2, 5, "☰"), (3, 1, "⌘")])

    def test_every_committed_notes_file_passes(self):
        files = glob.glob(os.path.join(HERE, "store-notes", "*", "*.txt"))
        self.assertTrue(files)
        for path in files:
            with open(path, encoding="utf-8") as handle:
                self.assertEqual(st.refused(handle.read()), [], path)


class MainTest(unittest.TestCase):
    def run_on(self, text):
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", suffix=".txt", delete=False) as handle:
            handle.write(text)
        self.addCleanup(os.unlink, handle.name)
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = st.main(["store_text.py", "ios_notes_file", handle.name])
        return code, out.getvalue()

    def test_a_clean_file_exits_0_and_prints_nothing(self):
        self.assertEqual(self.run_on("Folders are now called notebooks.\n"), (0, ""))

    def test_a_refused_character_exits_1_with_an_annotation(self):
        code, out = self.run_on("Line one\n- ☰ opens your notebooks\n")
        self.assertEqual(code, 1)
        self.assertIn(",line=2,col=3::ios_notes_file has U+2630 TRIGRAM FOR HEAVEN (☰)", out)
        self.assertTrue(out.startswith("::error file="))

    def test_an_invisible_character_is_to_be_removed(self):
        code, out = self.run_on("\ufeffFolders are now called notebooks.\n")
        self.assertEqual(code, 1)
        self.assertIn(",line=1,col=1::ios_notes_file has U+FEFF ZERO WIDTH NO-BREAK SPACE, "
                      "which the stores refuse; remove it", out)


if __name__ == "__main__":
    unittest.main()
