# Changelog

## [0.6.15](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.14...html2pdf-v0.6.15) (2026-12-26)


### Bug Fixes

* **security:** reject non-canonical IPv4 and metadata SSRF URLs in converters ([#65](https://github.com/kicksideai/converters/issues/65)) ([c40f197](https://github.com/kicksideai/converters/commit/c40f197860d49a3ade369883885dbe433508c28f))

## [0.6.14](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.13...html2pdf-v0.6.14) (2026-12-25)


### Bug Fixes

* **converters:** declare library manifest type, exclude lockfiles, and return native errors in pdf2image rasterize adapter ([#63](https://github.com/kicksideai/converters/issues/63)) ([89fa016](https://github.com/kicksideai/converters/commit/89fa0167124422501d846a93ab65d702e220d9b0))

## [0.6.13](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.12...html2pdf-v0.6.13) (2026-12-25)


### Bug Fixes

* **doc2md,html2pdf,pdf2image:** validate download and redirect URLs against public address ranges ([#60](https://github.com/kicksideai/converters/issues/60)) ([4638abd](https://github.com/kicksideai/converters/commit/4638abd48ee08aa9380f3d22c5f2e0b698d108bb))

## [0.6.12](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.11...html2pdf-v0.6.12) (2026-12-22)


### Bug Fixes

* each module's description says what a person can do with it ([#54](https://github.com/kicksideai/converters/issues/54)) ([5d47db3](https://github.com/kicksideai/converters/commit/5d47db34769ea2d4f71dce815e8050845e3b140e))

## [0.6.11](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.10...html2pdf-v0.6.11) (2026-11-16)


### Bug Fixes

* declare WASM limits at options.limits ([#46](https://github.com/kicksideai/converters/issues/46)) ([c4dc65b](https://github.com/kicksideai/converters/commit/c4dc65b1c1d1e8821716efbfd47a21f3144a1d70))

## [0.6.10](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.9...html2pdf-v0.6.10) (2026-11-16)


### Performance Improvements

* build the converters with WebAssembly SIMD ([38313e0](https://github.com/kicksideai/converters/commit/38313e009d1734ef6ab4ecbdfcf7dfead57d0130))

## [0.6.9](https://github.com/kicksideai/converters/compare/html2pdf-v0.6.8...html2pdf-v0.6.9) (2026-11-15)


### Performance Improvements

* accelerate document conversion on released runtimes ([6ba1dcb](https://github.com/kicksideai/converters/commit/6ba1dcbf72ecc70865941ae7200c41ddbd530dff))

## 0.6.8 (2026-10-17)

- Refresh packaged module descriptions and documentation.

## 0.6.5 (2026-10-08)

- Add selectable module access policies and native scope tests (fcef4be)
- test: refresh converter harness dependencies (7aab14b)

## 0.6.4

Current published Hub version.
