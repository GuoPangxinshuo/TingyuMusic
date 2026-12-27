"""Run with python3 -B -m unittest test_tingyu. All fixtures are disposable."""
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().with_name("tingyu")


def put(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def files(root):
    return {p.relative_to(root): p.read_bytes()
            for p in root.rglob("*") if p.is_file() and not p.is_symlink()}


class OrganizerTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        self.src = self.home / "Music/网易云音乐"
        self.one = self.home / "Desktop/1"
        self.two = self.home / "Desktop/2"
        for directory in (self.one, self.two):
            directory.mkdir(parents=True)
        self.song = Path("样例 & (1).ncm")
        self.lyric = self.song.with_suffix(".lrc")
        self.art = Path("meta/track-42.jpg")
        for name in (self.song, self.lyric, self.art):
            put(self.src / name, "placeholder " + str(name))

    def check_run(self, success):
        result = subprocess.run(
            [str(SCRIPT)], cwd=self.home, timeout=15, capture_output=True,
            env={"HOME": str(self.home), "TMPDIR": str(self.home),
                 "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "en_US.UTF-8"},
        )
        self.assertEqual(result.returncode == 0, success,
                         (result.stdout, result.stderr))

    def test_existing_matches_subfolders_and_rerun(self):
        nested = Path("专辑") / self.song
        extra = [nested, nested.with_suffix(".yrc"), Path("meta/资料/说明.txt"),
                 Path("单曲.flac"), Path("忽略.txt"), Path("下载.ncm.part")]
        for name in extra:
            put(self.src / name, "example " + str(name))
        before = files(self.src)
        for name in (self.lyric, self.art):
            put(self.two / name, before[name].decode("utf-8"))
        self.check_run(True)
        self.assertEqual(files(self.one), {p: before[p] for p in (self.song, nested)})
        self.assertEqual(files(self.two), {p: before[p] for p in
                                          [self.lyric, self.art] + extra[1:4]})
        self.assertEqual(files(self.src), {p: before[p] for p in extra[3:]})
        self.assertEqual(set(self.one.parent.iterdir()), {self.one, self.two})
        done = files(self.home)
        self.check_run(True)
        self.assertEqual(files(self.home), done)

    def test_same_size_conflict_keeps_all_originals(self):
        before = files(self.src)
        target = self.two / self.art
        different = "x" * len(before[self.art])
        put(target, different)
        self.check_run(False)
        self.assertEqual(files(self.src), before)
        self.assertEqual(target.read_bytes(), different.encode())

    def test_symlinked_subdirectory_does_not_redirect_writes(self):
        before = files(self.src)
        other = self.home / "other"
        other.mkdir()
        link = self.two / "meta"
        link.symlink_to(other, target_is_directory=True)
        self.check_run(False)
        self.assertEqual(files(self.src), before)
        self.assertTrue(link.is_symlink())
        self.assertEqual(list(other.iterdir()), [])

    def test_symlinked_target_does_not_count_as_copy(self):
        before = files(self.src)
        target = self.one / self.song
        target.symlink_to(self.src / self.song)
        self.check_run(False)
        self.assertEqual(files(self.src), before)
        self.assertTrue(target.is_symlink())

    def test_missing_destination_keeps_originals(self):
        before = files(self.src)
        for directory in (self.one, self.two):
            with self.subTest(directory=directory.name):
                directory.rmdir()
                self.check_run(False)
                self.assertFalse(directory.exists())
                self.assertEqual(files(self.src), before)
                directory.mkdir()


if __name__ == "__main__":
    unittest.main()
