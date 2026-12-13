#!/usr/bin/env python3
"""Check physical custom output labels, writes and re-exported DVI against LaTeX."""
from compare_tex_document import ROOT
from verify_math_box_destinations import main


if __name__ == '__main__':
    main(ROOT / 'Tests/Fixtures/custom-output-destinations', __doc__)
