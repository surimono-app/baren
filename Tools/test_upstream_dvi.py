"""Stand-alone tests for the horizontal upDVItype report reader."""

import re
import unittest

from upstream_dvi import observe_dvi


# An original two-page report. The TeX page counters deliberately repeat.
REPORT = """\
This is upDVItype, Version 3.6-p221203
Options selected:
  Starting page = *
  Maximum number of pages = 1000000
  Output level = 4 (the works)
  Resolution = 300.00000000 pixels per inch
numerator/denominator=25400000/473628672
magnification=1000;       0.00006334 pixels per DVI unit
''
Postamble starts at byte 213.
maxv=1000000, maxh=1000000, maxstackdepth=1, totalpages=2
Font 1: ujlreq scaled 1200 (JFM)---loaded at size 786432 DVI units
 (this font is magnified 120%)
Font 0: cmr10---loaded at size 655360 DVI units

15: beginning of page 8
60: fntdef1 0 {243}: cmr10
81: fntnum0 {171} current font is cmr10
82: right2 -300 {144} h:=0-300=-300, hh:=0
85: down1 -4 {157} v:=0-4=-4, vv:=0
87: push {141}
level 0:(h=-300,v=-4,w=0,x=0,y=0,z=0,hh=0,vv=0)
88: w1 10 {148} h:=-300+10=-290, hh:=0
90: w0 10 {147} h:=-290+10=-280, hh:=0
91: x1 -5 {153} h:=-280-5=-285, hh:=0
93: x0 -5 {152} h:=-285-5=-290, hh:=0
94: y1 12 {162} v:=-4+12=8, vv:=0
96: y0 12 {161} v:=8+12=20, vv:=0
97: z1 -1 {167} v:=20-1=19, vv:=0
99: z0 -1 {166} v:=19-1=18, vv:=0
100: put1 65 {133}("41)
102: setchar65 ("41) h:=-290+491521=491231, hh:=31
[A]
103: setrule {132} height 6, width 7 (1x1 pixels)
 h:=491231+7=491238, hh:=31
112: putrule {137} height 8, width 9 (1x1 pixels)
121: setrule {132} height 0, width -6 (invisible)
 h:=491238-6=491232, hh:=30
130: fntdef1 1 {243}: ujlreq
152: fntnum1 {172} current font is ujlreq
153: pop {142}
level 0:(h=-300,v=-4,w=0,x=0,y=0,z=0,hh=0,vv=0)
154: set2 26085 {129}("65E5) type=0 h:=-300+786432=786132, hh:=50
[?\x00]
157: xxx ' {239}test'
163: nop {138}
164: eop {140}

165: beginning of page 8
210: fntnum0 {171} current font is cmr10
211: setchar65 ("41) h:=0+491521=491521, hh:=31
[A]
212: eop {140}
"""


class ObserveDVITests(unittest.TestCase):
    def test_horizontal_glyphs_and_rules(self):
        inch = 4736287
        self.assertEqual(observe_dvi(REPORT), dict(
            pages=2,
            glyphs=[
                [0, "cmr10", 655360, 65, inch - 290, inch + 18, 491521],
                [0, "cmr10", 655360, 65, inch - 290, inch + 18, 491521],
                [0, "ujlreq", 786432, 26085, inch - 300, inch - 4, 786432],
                [1, "cmr10", 655360, 65, inch, inch, 491521],
            ],
            rules=[
                [0, inch + 491231, inch + 12, 7, 6],
                [0, inch + 491238, inch + 10, 9, 8],
            ],
            specials=[[0, inch + 786132, inch - 4, "test"]],
        ))

    def test_declared_depth_is_an_upper_bound(self):
        self.assertEqual(observe_dvi(REPORT.replace("maxstackdepth=1", "maxstackdepth=2")),
                         observe_dvi(REPORT))
        with self.assertRaisesRegex(ValueError, "stack depth"):
            observe_dvi(REPORT.replace("maxstackdepth=1", "maxstackdepth=0"))

    def test_font_selection_crosses_the_single_byte_boundary(self):
        def numbered(key, command):
            return (REPORT.replace("Font 1:", f"Font {key}:")
                    .replace("fntdef1 1 ", f"fntdef1 {key} ")
                    .replace("fntnum1 {172}", command))

        old = numbered(63, "fntnum63 {234}")
        new = numbered(67, "fnt1 67 {235}").replace("byte 213.", "byte 214.")
        # fnt1 adds one operand byte before the following pop.
        new = re.sub(r"^(\d+):", lambda m: f"{int(m[1]) + (int(m[1]) > 152)}:",
                     new, flags=re.MULTILINE)
        self.assertEqual(observe_dvi(old), observe_dvi(REPORT))
        self.assertEqual(observe_dvi(new), observe_dvi(old))

    def test_truncated_or_missing_command_is_rejected(self):
        incomplete_reports = [
            REPORT[:-1],
            REPORT[:REPORT.index("165: beginning")],
            REPORT.replace("163: nop {138}\n", ""),
            REPORT.replace(" h:=491231+7=491238, hh:=31\n", ""),
            REPORT.replace("157: xxx ' {239}test'\n", ""),
        ]
        for text in incomplete_reports:
            with self.subTest(length=len(text)), self.assertRaises(ValueError):
                observe_dvi(text)

    def test_missing_or_inconsistent_fonts_are_rejected(self):
        cases = [
            ('Font 0: cmr10---loaded at size 655360 DVI units\n', "", "postamble font"),
            ("---loaded at size 655360 DVI units", "---not loaded, TFM file can't be opened!", "failed to load"),
            ("Font 0: cmr10", "Font 0: ../cmr10", "failed to load"),
            ("Font 1: ujlreq", "Font 0: ujlreq", "duplicate font"),
            ("size 655360 DVI units", "size 0 DVI units", "invalid font size"),
            ("81: fntnum0 {171} current font is cmr10", "81: fntnum2 {173} current font is cmr10",
             "undefined font"),
            ("210: fntnum0 {171} current font is cmr10", "210: nop {138}", "without a selected font"),
        ]
        for old, new, message in cases:
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, message):
                observe_dvi(REPORT.replace(old, new))

    def test_direction_opcode_and_register_corruption_are_rejected(self):
        cases = [
            ("163: nop {138}", "163: dir 1 {255}", "unsupported DVI direction"),
            ("level 0:(h=-300,v=-4,w=0", "level 0:(h=-300,v=-4,w=1", "inconsistent push or pop"),
            ("x0 -5 {152}", "x0 -4 {152}", "inconsistent saved x"),
            ("v:=19-1=18", "v:=18-1=18", "inconsistent v"),
            ("set2 26085 {129}", "set2 26085 {130}", "operation name"),
            ('("65E5) type=0', '("65E6) type=0', "invalid character slot"),
            ("type=0 h:=-300", "h:=-300", "missing Japanese metric"),
            ('{133}("41)', '{133}("41) h:=-290+1=-289, hh:=0', "unexpected motion"),
            ("height 6, width 7 (1x1 pixels)", "height 6, width 7 (invisible)", "invalid rule dimensions"),
            ("totalpages=2", "totalpages=3", "missing page"),
        ]
        for old, new, message in cases:
            with self.subTest(new=new), self.assertRaisesRegex(ValueError, message):
                observe_dvi(REPORT.replace(old, new))

    def test_put_without_observed_width_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "put character 66 .* has no observed set width"):
            observe_dvi(REPORT.replace('put1 65 {133}("41)', 'put1 66 {133}("42)'))

    def test_conflicting_width_is_rejected(self):
        text = REPORT.replace("h:=0+491521=491521", "h:=0+491520=491520")
        with self.assertRaisesRegex(ValueError, "inconsistent width"):
            observe_dvi(text)


if __name__ == "__main__":
    unittest.main()
