// Standalone uniffi-bindgen entrypoint (uniffi 0.28, library mode).
// Declared in Cargo.toml as `[[bin]] name = "uniffi-bindgen"`.
// Usage: cargo run --bin uniffi-bindgen -- generate --library <dylib> --language swift --out-dir <dir>
fn main() {
    uniffi::uniffi_bindgen_main()
}
