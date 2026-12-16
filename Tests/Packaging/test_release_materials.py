"""Public source staging rejects traversal, escaping links and private Git metadata."""
import hashlib
import importlib.util
import io
import subprocess
from pathlib import Path
import tarfile
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('release_materials', ROOT/'Scripts/release-materials.py')
materials = importlib.util.module_from_spec(spec); spec.loader.exec_module(materials)


class ReleaseMaterialsTests(unittest.TestCase):
    def test_archive_preserves_source_and_licenses_without_git_metadata(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder); source = root/'source'; source.mkdir()
            (source/'code.go').write_text('package publicfixture\n')
            (source/'LICENSE').write_text('public fixture license')
            (source/'.git').mkdir(); (source/'.git/config').write_text('excluded public canary')
            (source/'.build').mkdir(); (source/'.build/canary').write_text('excluded public canary')
            destination = root/'source.tar.gz'
            materials.archive(destination, [(source, 'dependency')])
            with tarfile.open(destination) as archive:
                names = set(archive.getnames())
                self.assertIn('dependency/code.go', names)
                self.assertIn('dependency/LICENSE', names)
                self.assertFalse(any('.git' in Path(n).parts or '.build' in Path(n).parts for n in names))
                self.assertTrue(all(m.uid == 0 and m.gid == 0 and not m.uname and not m.gname for m in archive))

    def test_escaping_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder); source = root/'source'; source.mkdir()
            (root/'outside').write_text('excluded public canary')
            (source/'link').symlink_to(root/'outside')
            with self.assertRaises(ValueError): materials.archive(root/'out.tar.gz', [(source, 'dependency')])

    def test_internal_symlink_is_delivered_as_source_contents(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder); source = root/'source'; source.mkdir()
            (source/'code').write_text('public fixture')
            (source/'alias').symlink_to('code')
            materials.archive(root/'out.tar.gz', [(source, 'dependency')])
            with tarfile.open(root/'out.tar.gz') as archive:
                self.assertEqual(archive.extractfile('dependency/alias').read(), b'public fixture')

    def test_archive_prefix_cannot_escape(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder); source = root/'source'; source.mkdir()
            for prefix in ['../outside', '/outside']:
                with self.assertRaises(ValueError): materials.archive(root/'out.tar.gz', [(source, prefix)])

    def test_source_inventory_contains_every_separate_runtime(self):
        config = materials.source_config()
        self.assertEqual({e['component'] for e in config['archives']}, {'tor', 'tor-build-recipes', 'lyrebird', 'node', 'monero'})


class SourceDownloadTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.source = b'public test source'
        self.entry = dict(name='example.tar.gz', url='https://upstream.invalid/source',
                          sha256=hashlib.sha256(self.source).hexdigest())
        self.mirror = dict(name='bundle.tar.gz', url='https://mirror.invalid/bundle')
        self.target = self.root/'.build/release-download'/self.entry['name']
        self.bundle = self.root/'bundle.tar.gz'
        self.make_bundle(self.source)
        self.downloads = []
        self.response = b'<html>unavailable</html>'
        for override in (patch.object(materials, 'ROOT', self.root),
                         patch.object(materials, 'source_config', return_value=dict(archives=[self.entry], mirror=self.mirror)),
                         patch.object(materials, 'download', self.download)):
            override.start()
            self.addCleanup(override.stop)

    def make_bundle(self, data, kind=tarfile.REGTYPE):
        info = tarfile.TarInfo('upstream/' + self.entry['name'])
        info.type = kind
        info.size = len(data)
        with tarfile.open(self.bundle, 'w:gz') as archive:
            archive.addfile(info, io.BytesIO(data))
        self.mirror['sha256'] = materials.digest(self.bundle)

    def download(self, url, destination):
        self.downloads.append(url)
        if url == self.mirror['url']:
            destination.write_bytes(self.bundle.read_bytes())
        elif self.response is None:
            raise subprocess.CalledProcessError(22, 'curl')
        else:
            destination.write_bytes(self.response)

    def test_valid_origin_and_cache_skip_mirror(self):
        self.response = self.source
        materials.fetch()
        materials.fetch()
        self.assertEqual(self.downloads, [self.entry['url']])
        self.assertEqual(self.target.read_bytes(), self.source)

    def test_html_in_place_of_archive_and_http_failure_use_pinned_copy(self):
        for response in (b'<html>unexpected</html>', None):
            self.response = response
            self.downloads.clear()
            materials.fetch()
            self.assertEqual(self.downloads, [self.entry['url'], self.mirror['url']])
            self.assertEqual(self.target.read_bytes(), self.source)
            self.target.unlink()

    def test_unverified_bundle_is_never_opened(self):
        self.bundle.write_bytes(b'invalid')
        with self.assertRaisesRegex(ValueError, 'bundle hash mismatch'):
            materials.fetch()
        self.assertFalse(self.target.exists())

    def test_valid_bundle_cannot_replace_a_pinned_digest(self):
        self.make_bundle(b'different source')
        with self.assertRaisesRegex(ValueError, 'Mirrored source hash mismatch'):
            materials.fetch()
        self.assertFalse(self.target.exists())

    def test_symlink_is_not_a_source_archive(self):
        self.make_bundle(b'', tarfile.SYMTYPE)
        with self.assertRaisesRegex(ValueError, 'regular upstream archive'):
            materials.fetch()
        self.assertFalse(self.target.exists())


if __name__ == '__main__': unittest.main()
