# IEEE Access submission source

LaTeX source of the manuscript as submitted to IEEE Access (manuscript Access-2026-67556, 17 Dec 2026),
built on the `ieeeaccess` class from the IEEE Access author template (`ACCESS_latex_template_20260513`).
The corrected Conclusion sentence (see preprint v2, <https://doi.org/10.5281/zenodo.25703969>) is included.

Build: `pdflatex main && bibtex main && pdflatex main && pdflatex main` (10 pages).
The preprint version of the same manuscript (IEEEtran class) is `../main.tex`.

Note: `ieeeaccess.cls`, `spotcolor.sty`, the `t1-*` font files, `*.fd`, `*.map`, `logo.png`, `bullet.png` and
`notaglinelogo.png` are IEEE's, redistributed unchanged from the IEEE Access author template for reproducibility
of the build only; they are not covered by this repository's Apache-2.0 licence. `author1.jpg` is the author's photo.
