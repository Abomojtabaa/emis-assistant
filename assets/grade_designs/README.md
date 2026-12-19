# Grade report artwork

The six original PNG frames and selected decorative emblem remain unchanged.
The exporter preserves the original ribbons, replaces the previous emblem only
in its local area, and renders the Arabic title on the decorative ribbon.
The logo is an artistic design, not an authenticated government seal; the
original ministry logo remains available for other features.

Decorated sheets reserve separate rows for the artwork and repeat the header,
column headings, principal name and footer on each calculated A4 print page.
Manual row breaks use fixed width-based print scaling. The application retrieves
the principal from EMIS school information; missing names are marked as
unavailable, never invented. All grade values remain editable cells.

See lib/grade_report_export.dart and test/grade_report_export_test.dart.

A4 output sizes physical columns and rows at 100% scale, sets an explicit
print area per classroom and centers it horizontally, with height-based manual
row breaks. No tall filler rows are inserted before the principal and footer.

Narrow print margins (0.14 inch left/right, 0.22 inch top/bottom) retain extra
physical safety allowances. Full-width ribbon images are composed separately
from the aspect-preserving emblem and title. RTL outside borders and merged
name-cell border styles are explicitly restored after merging.
