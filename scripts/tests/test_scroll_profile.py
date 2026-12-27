import importlib.util
import pathlib
import unittest

PATH = pathlib.Path(__file__).resolve().parents[1] / "scroll-profile.py"
SPEC = importlib.util.spec_from_file_location("scroll_profile", PATH)
profile = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(profile)

REPORT = """Call graph:
    100 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
    + 100 start  (in dyld) + 1  [0x1]
    +   60 mach_msg  (in libsystem_kernel.dylib) + 1  [0x2]
    +   ! 60 mach_msg2_trap  (in libsystem_kernel.dylib) + 1  [0x3]
    +   40 layout  (in SwiftUI) + 1  [0x4]
    +     30 Cover.body.getter  (in AnimeCompanion.debug.dylib) + 1  [0x5]
    +     : 20 Cover.body.getter  (in AnimeCompanion.debug.dylib) + 1  [0x6]
    +     10 draw  (in QuartzCore) + 1  [0x7]
    100 Thread_2
    + 100 other  (in AnimeCompanion) + 1  [0x8]
"""


class ScrollProfileTests(unittest.TestCase):
    def test_counts_work_on_the_main_thread_only(self):
        total, busy, test, own, others, ends = profile.summary(REPORT)
        self.assertEqual((total, busy, test), (100, 40, 0))
        self.assertEqual(dict(own), {"Cover.body.getter": 30})
        self.assertEqual(others["layout"], 40)
        self.assertEqual(dict(ends), {"Cover.body.getter": 30, "draw": 10})

    def test_answers_to_the_test_are_not_the_apps_work(self):
        text = REPORT.replace("draw ", "__XCTPerformOnMainRunLoop_block_invoke ")
        total, busy, test, _, others, _ = profile.summary(text)
        self.assertEqual((total, busy, test), (100, 30, 10))
        self.assertNotIn("__XCTPerformOnMainRunLoop_block_invoke", others)

    def test_an_empty_report_says_so(self):
        self.assertIn("nothing recorded", profile.report("", "Home"))


if __name__ == "__main__":
    unittest.main()
