#!/usr/bin/env python3
"""Check box leaders, write suppression and re-exported DVI against LaTeX."""
from compare_tex_document import ROOT
from verify_math_box_destinations import main


if __name__ == '__main__':
    main(ROOT / 'Tests/Fixtures/box-leaders', __doc__)
