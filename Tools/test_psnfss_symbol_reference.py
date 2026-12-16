"""Source-only tests, with an opt-in integration against the exact local profile."""
import errno
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock
import contextlib
import io
import json
import os
import unittest

from verify_psnfss_symbol_reference import (
    PROFILE, SymbolReferenceError, _check_native_encoding, _check_routing, _read_pinned,
    main, verify_reference,
)


EXPECTED = ((71, "Gamma"), (68, "Delta"), (81, "Theta"), (76, "Lambda"),
            (88, "Xi"), (80, "Pi"), (83, "Sigma"), (161, "Upsilon1"),
            (70, "Phi"), (89, "Psi"), (87, "Omega"))
WIDTHS = (632291, 641729, 776995, 719323, 676332, 805306, 620757, 650117,
          800063, 833618, 805306)


def pfb_header(source=None):
    """Synthetic printable header, never a real font program."""
    if source is None:
        lines = [b"/FontName /StandardSymL def", b"/version (001.005) readonly def",
                 b"/FontType 1 def", b"/FontMatrix [0.001 0.0 0.0 0.001 0.0 0.0] readonly def",
                 b"/Encoding 256 array", b"dup 85 /Upsilon put"]
        lines += [f"dup {slot} /{name} put".encode("ascii") for slot, name in EXPECTED]
        source = b"\n".join(lines) + b"\ncurrentfile eexec\n"
    return b"\x80\x01" + len(source).to_bytes(4, "little") + source + b"\x80\x02"


def args(paths):
    pdf_map, pfb, tfm = paths
    return ["--profile", PROFILE, "--pdftex-map", str(pdf_map),
            "--symbol-pfb", str(pfb), "--symbol-tfm", str(tfm)]


class SymbolReferenceTests(unittest.TestCase):
    def test_native_codes_not_unicode_alias_or_reencoded_slots(self):
        fake = pfb_header()
        self.assertEqual(_check_native_encoding(fake), EXPECTED)
        clear = fake[6:-2]
        for source in (
            clear.replace(b"161 /Upsilon1", b"161 /Upsilon "),
            clear.replace(b"161 /Upsilon1", b"160 /Upsilon1"),
            clear.replace(b"161 /Upsilon1", b"161 /.notdef"),
            clear.replace(b"/StandardSymL", b"/StandardSymbolsPS"),
            clear.replace(b"(001.005)", b"(002.000)"),
            clear.replace(b"0.001 0.0", b"0.001 0.1", 1),
            clear.replace(b"/Encoding 256 array", b"/Encoding StandardEncoding"),
            clear.replace(b"currentfile eexec", b"dup 161 /Upsilon put\ncurrentfile eexec"),
        ):
            with self.subTest(source=source), self.assertRaises(SymbolReferenceError):
                _check_native_encoding(pfb_header(source))
        for data in (b"", fake[:-1], fake[:2] + b"\xff" * 4 + fake[6:]):
            with self.subTest(data=data[:6]), self.assertRaises(SymbolReferenceError):
                _check_native_encoding(data)

    def test_only_exact_embedded_native_map_route_passes(self):
        _check_routing(b"% fixture\npsyr StandardSymL <usyr.pfb\nother Outline\n")
        for bad in (b"psyr Symbol\n", b"psyr StandardSymL\n",
                    b'psyr StandardSymL ".167 SlantFont" <usyr.pfb\n',
                    b'psyr StandardSymL "TeXBase1Encoding ReEncodeFont" <8r.enc <usyr.pfb\n',
                    b"psyr StandardSymL <wrong.pfb\n",
                    b"psyr StandardSymbolsPS <StandardSymbolsPS.t1\n",
                    b"psyr StandardSymL <usyr.pfb\npsyr Symbol\n",
                    b"% psyr StandardSymL <usyr.pfb\n"):
            with self.subTest(bad=bad), self.assertRaises(SymbolReferenceError):
                _check_routing(bad)

    def test_bounded_regular_file_pin_and_same_length_change(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            path = root / "fixture"
            pin = (4, sha256(b"test").hexdigest())
            path.write_bytes(b"test")
            self.assertEqual(_read_pinned(path, "test", pin), b"test")
            for data in (b"weft", b"tes", b"test!"):
                path.write_bytes(data)
                with self.assertRaisesRegex(SymbolReferenceError, "Wrong test"):
                    _read_pinned(path, "test", pin)
            if hasattr(os, "mkfifo"):
                pipe = root / "fifo"
                os.mkfifo(pipe)
                with self.assertRaises(SymbolReferenceError):
                    _read_pinned(pipe, "test", pin)
            for rejected in (root, root / "missing"):
                with self.assertRaises(SymbolReferenceError):
                    _read_pinned(rejected, "test", pin)

    def test_cli_requires_named_profile_and_all_explicit_inputs(self):
        with mock.patch("verify_psnfss_symbol_reference.verify_reference") as verify:
            for options in ([], ["--profile", PROFILE], ["--profile", "guess"] + args(("a", "b", "c"))[2:]):
                with self.subTest(options=options), contextlib.redirect_stderr(io.StringIO()):
                    with self.assertRaises(SystemExit) as error:
                        main(options)
                    self.assertEqual(error.exception.code, 2)
            verify.assert_not_called()

    def test_usage_errors_redact_unknown_profile_and_extra_paths(self):
        with TemporaryDirectory() as folder:
            secret = "source-path-test-token"
            private_path = str(Path(folder) / secret)
            explicit = args(("map", "pfb", "tfm"))
            for options in ([*explicit, private_path],
                            [*explicit, f"--unexpected={private_path}"],
                            ["--profile", private_path, *explicit[2:]]):
                stdout, stderr = io.StringIO(), io.StringIO()
                with self.subTest(kind=options[0]):
                    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
                        with self.assertRaises(SystemExit) as error:
                            main(options)
                    self.assertEqual(error.exception.code, 2)
                    self.assertEqual(stdout.getvalue(), "")
                    self.assertNotIn(secret, stderr.getvalue())
                    self.assertNotIn(folder, stderr.getvalue())

    def test_help_remains_explicit(self):
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            with self.assertRaises(SystemExit) as error:
                main(["--help"])
        self.assertEqual(error.exception.code, 0)
        self.assertEqual(stderr.getvalue(), "")
        for flag in ("--profile", "--pdftex-map", "--symbol-pfb", "--symbol-tfm"):
            self.assertIn(flag, stdout.getvalue())

    def assert_fd_closed(self, fd):
        try:
            os.fstat(fd)
        except OSError as error:
            self.assertEqual(error.errno, errno.EBADF)
        else:
            os.close(fd)
            self.fail("Reference input left an open descriptor")

    def test_repeated_directory_inputs_close_each_opened_descriptor(self):
        raw_open = os.open
        with TemporaryDirectory() as folder:
            for _ in range(3):
                opened = []

                def track(*args, **kwargs):
                    fd = raw_open(*args, **kwargs)
                    opened.append(fd)
                    return fd

                with mock.patch("verify_psnfss_symbol_reference.os.open", track):
                    with self.assertRaises(SymbolReferenceError):
                        _read_pinned(Path(folder), "test", (4, "unused"))
                self.assertEqual(len(opened), 1)
                self.assert_fd_closed(opened[0])

    def test_stream_wrapper_failure_still_closes_regular_file_descriptor(self):
        raw_open = os.open
        opened = []

        def track(*args, **kwargs):
            fd = raw_open(*args, **kwargs)
            opened.append(fd)
            return fd

        with TemporaryDirectory() as folder:
            file = Path(folder) / "fixture"
            file.write_bytes(b"test")
            with mock.patch("verify_psnfss_symbol_reference.os.open", track):
                with mock.patch("verify_psnfss_symbol_reference.os.fdopen", side_effect=OSError()):
                    with self.assertRaises(SymbolReferenceError):
                        _read_pinned(file, "test", (4, "unused"))
            self.assertEqual(len(opened), 1)
            self.assert_fd_closed(opened[0])

    def test_reference_native_addresses_match_original_virtual_routing(self):
        from psnfss_f0 import Role, operator_recipes
        from test_psnfss_vf import PSNFSSRawVFBindingTests as Archive

        Archive.setUpClass()
        recipes = operator_recipes(**Archive().operator_inputs())
        routes = [(slot, r.pieces[0].slot, r.pieces[0].advance)
                  for slot, r in recipes.items() if slot < len(EXPECTED)
                  and r.pieces[0].role == Role.SYMBOL_NATIVE]
        self.assertEqual(routes, [(v, s, w) for v, ((s, _), w) in enumerate(zip(EXPECTED, WIDTHS))])

    def test_reference_success_is_not_possible_from_structural_header_only(self):
        with TemporaryDirectory() as folder:
            root = Path(folder)
            pfb = root / "plausible.pfb"
            mapping = root / "plausible.map"
            tfm = root / "plausible.tfm"
            pfb.write_bytes(pfb_header())
            mapping.write_bytes(b"psyr StandardSymL <usyr.pfb\n")
            tfm.write_bytes(b"not a TFM")
            stdout, stderr = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
                self.assertEqual(main(args((mapping, pfb, tfm))), 1)
            self.assertEqual(stdout.getvalue(), "")
            self.assertIn("Wrong pdftex.map", stderr.getvalue())
            self.assertNotIn(folder, stderr.getvalue())


class ExactMacTeXSymbolReferenceTests(unittest.TestCase):
    def setUp(self):
        root = os.environ.get("BAREN_TEST_SYMBOL_TEXMF_ROOT")
        if root is None:
            self.skipTest("Set BAREN_TEST_SYMBOL_TEXMF_ROOT for the captured TeX Live 2026 profile")
        self.assertTrue(root, "Explicitly configured reference must not be empty")
        root = Path(root)
        self.paths = (root / "texmf-var/fonts/map/pdftex/updmap/pdftex.map",
                      root / "texmf-dist/fonts/type1/urw/symbol/usyr.pfb",
                      root / "texmf-dist/fonts/tfm/adobe/symbol/psyr.tfm")

    def test_exact_capture_matches_both_route_and_physical_metric(self):
        observed = verify_reference(*self.paths)
        self.assertEqual(observed["profile"], PROFILE)
        self.assertEqual(observed["fontName"], "StandardSymL")
        self.assertEqual(observed["version"], "001.005")
        self.assertEqual(observed["pdftexMap"], "psyr StandardSymL <usyr.pfb")
        self.assertEqual([(r["slot"], r["name"]) for r in observed["slots"]], list(EXPECTED))
        self.assertEqual(tuple(r["tfmAdvanceFix"] for r in observed["slots"]), WIDTHS)
        self.assertEqual(observed["evidence"], "exact local inputs only; no rendering")
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            self.assertEqual(main(args(self.paths)), 0)
        self.assertEqual(json.loads(stdout.getvalue()), observed)
        self.assertNotIn(str(self.paths[0].parents[5]), stdout.getvalue())

    def test_same_size_input_changes_are_refused_without_copying_a_font(self):
        # Mutate only a single byte of the computed SHA-256 at the IO boundary
        # for each real input; real files are opened read-only and never copied.
        for field, path in zip(("pdftex.map", "usyr.pfb", "psyr.tfm"), self.paths):
            def wrong_digest(data):
                if len(data) == path.stat().st_size:
                    return sha256(data[:-1] + bytes([data[-1] ^ 1]))
                return sha256(data)
            with self.subTest(field=field), mock.patch("verify_psnfss_symbol_reference.sha256", wrong_digest):
                with self.assertRaisesRegex(SymbolReferenceError, f"Wrong {field}"):
                    verify_reference(*self.paths)


if __name__ == "__main__":
    unittest.main()
