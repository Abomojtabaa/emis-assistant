# Grade report artwork

The six original transparent PNG frames and the user-selected decorative emblem are bundled in the application. The original files are preserved unchanged.

- classic_frame.png
- modern_frame.png
- colorful_frame.png
- print_frame.png
- cards_frame.png
- statistics_frame.png
- ministry_logo_decorative.png

Each design now loads its matching frame and the decorative emblem from this directory. The exporter crops the frame into separate transparent header and footer bands, removes the middle portion of the header to avoid a duplicate emblem, and places the selected emblem at the centre. Both bands occupy reserved worksheet rows, so the artwork does not overlap editable student and grade cells. The design selector displays the actual frame thumbnail.

The decorative emblem is artwork, not an authenticated Ministry of Education seal. The report identifies itself as an unofficial EMIS Assistant design. The original assets/archive/ministry_logo.png remains unchanged for other features.

The asset directory is registered in pubspec.yaml. See lib/grade_report_export.dart and test/grade_report_export_test.dart.
