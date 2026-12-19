# Grade report artwork

Reserved directory for the six transparent report frames and the optional decorative emblem selected for the Excel grade designs.

Expected files (PNG with alpha transparency):

- classic_frame.png
- modern_frame.png
- colorful_frame.png
- print_frame.png
- cards_frame.png
- statistics_frame.png
- ministry_logo_decorative.png

The generated decorative emblem is not an authenticated Ministry of Education emblem. Keep the original `assets/archive/ministry_logo.png` unchanged. Do not represent the generated artwork as an official government seal.

The directory is registered in pubspec.yaml. The PNG files must be uploaded before the exporter is wired to them; this commit does not contain the PNGs or change the current exporter.
