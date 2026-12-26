"""Exercise the fixture lifecycle without starting Codex or using personal data."""

import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

from Tools import fixtures


class TestServer:
    def __init__(self):
        self.threads = {}
        self.archived = []

    def call(self, method, **params):
        if method in ("initialize", "initialized"):
            return
        if method == "thread/start":
            identifier = str(uuid.uuid4())
            thread = dict(id=identifier, cwd=params["cwd"], preview="", turns=[],
                          status={"type": "notLoaded"})
            self.threads[identifier] = thread
            return {"thread": thread}
        thread = self.threads[params["threadId"]]
        if method == "thread/name/set":
            thread["name"] = params["name"]
        elif method == "thread/read":
            return {"thread": thread}
        elif method == "thread/archive":
            self.archived.append(thread["id"])
        else:
            raise AssertionError(method)


class FixtureTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.state = Path(folder.name) / "test.json"
        override = patch.object(fixtures, "state", self.state)
        override.start()
        self.addCleanup(override.stop)
        self.server = TestServer()
        with patch("builtins.print"):
            fixtures.main("create", self.server)

    def test_archive_both_after_verification(self):
        self.assertEqual(self.state.stat().st_mode & 0o777, 0o600)
        with patch("builtins.print"):
            fixtures.main("check", self.server)
            fixtures.main("archive", self.server)
        self.assertEqual(self.server.archived, list(self.server.threads))
        self.assertFalse(self.state.exists())

    def test_changed_second_chat_prevents_either_archive(self):
        second = list(self.server.threads.values())[1]
        for change in (dict(status={"type": "active"}), dict(status={}), dict(turns=[{}]),
                       dict(turns=None), dict(name="CS"), dict(id=str(uuid.uuid4())),
                       dict(cwd="/"), dict(preview="text")):
            with self.subTest(keys=list(change)), patch.dict(second, change):
                with self.assertRaises(RuntimeError):
                    fixtures.main("archive", self.server)
                self.assertEqual(self.server.archived, [])
                self.assertTrue(self.state.exists())

    def test_existing_manifest_blocks_creation(self):
        with self.assertRaises(RuntimeError):
            fixtures.main("create", self.server)
        self.assertEqual(len(self.server.threads), 2)

    def test_duplicate_identifiers_fail_closed(self):
        entry = {"id": next(iter(self.server.threads))}
        fixtures.save({"title": fixtures.title, "entries": [entry, entry]})
        with self.assertRaises(RuntimeError):
            fixtures.main("archive", self.server)
        self.assertEqual(self.server.archived, [])


if __name__ == "__main__":
    unittest.main()
