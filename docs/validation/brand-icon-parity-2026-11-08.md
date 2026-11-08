# Brand icon appearance parity

The approved light and dark orange artwork now produces 1024px macOS icon resources with a restrained Icon Composer perimeter. Runtime macOS appearance changes select the matching PNG. Windows exports light and dark ICOs (16, 24, 32, 48, 64, 128, 256px), selects the matching window icon at initialization and theme changes, and uses matching onboarding PNGs. Executable and tray icons keep the dark fallback.

Validation on macOS:

- Signed macOS bundle built, launched, and observed in Finder and the running control bar.
- Rust tests passed; Swift ran 1818 tests with 65 skipped and no failures.
- Optimized native core and neural startup regression passed.
- Windows portable policy tests: 641 passed after aligning settings section order with macOS.
- Windows recovery tests: 14 passed using the rebuilt native core.
- Windows ICO frame sizes and transparency verified for both appearances.
- Web production build passed. Web lint reports existing state-in-effect errors in theme-toggle.tsx and theme-provider.tsx.
- Whole-repository CodeScene safeguard reports complexity regressions in the broader pending onboarding/AI changes. The icon exporter scored 10.0 in its scoped review.
- Native WinUI build cannot be verified on macOS: the Windows XAML compiler did not create output.json. Actual Windows rendering and live theme switching remain to be verified on Windows.

The regression script stopped at the original settings-order failure; policy and recovery suites were rerun successfully after correcting the order. No native Windows success is inferred from portable tests.
