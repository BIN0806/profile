import unittest
from pathlib import Path
from Tools.activity import signal, title


class ActivityTests(unittest.TestCase):
    entry = {"id": "disposable"}
    folder = Path("/test")

    def check(self, **values):
        thread = {**self.entry, "name": title, "cwd": str(self.folder),
                  "status": {"type": "idle"}, **values}
        return signal(thread, self.entry, self.folder)

    def test_unverified_is_not_idle(self):
        for status in [None, {}, {"type": "notLoaded"}, {"type": "systemError"}]:
            self.assertEqual(self.check(status=status), "unknown")
        for changed in [{"id": "other"}, {"name": "other"}, {"cwd": "/elsewhere"}]:
            self.assertEqual(self.check(**changed), "unknown")

    def test_verified_active_and_idle(self):
        self.assertEqual(self.check(status={"type": "active"}), "active")
        self.assertEqual(self.check(), "idle")
