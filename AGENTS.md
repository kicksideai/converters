# Agent instructions

## Module Wikipedia, documentation & contracts

* **Canonical Module Wikipedia:** Read [`kicksideai/docs/building-modules/canonical-handbook.md`](https://github.com/kicksideai/docs/blob/main/building-modules/canonical-handbook.md) and [`building-modules/index.md`](https://github.com/kicksideai/docs/blob/main/building-modules/index.md) before modifying converter modules, WASM assets, or registry definitions.
* **In-app & MCP documentation tools:** Inside KickSide, read docs via `ListDocs` / `ReadDoc` (`kickside/docs`) and live `kb10` Wiki knowledge bases via `ListWikiPages` / `ReadWikiPage` / `GetWikiLinks`.
* **Module Hub READMEs & repo contracts:** Every publishable module in `.github/modules.json` (`doc2md`, `html2pdf`, `pdf2image`) must declare `readme: file://README.md` on its `ns.definition` and ship a non-empty user-facing `README.md` alongside it, verified by `node --test scripts/module-readmes.test.mjs scripts/wasm-paths.test.mjs`.
* **Zero Python (`.py`) policy:** Author repository scripts and contract tests in **Node.js 22 (`.mjs`)** and **Lua** (alongside the Rust/C WASM converter sources). Never add `.py` files.
* **Core module invariants:** Keep SPDX headers intact, preserve third-party notices, commit regenerated WASM assets with matching SHA-256 registry hashes, and use Release Please generic markers.

## Commits and pull requests

* Write each commit message and each pull request title in the [Conventional Commits 1.0.0](https://www.conventionalcommits.org/en/v1.0.0/) format: `<type>[optional scope]: <description>`.
* Use one of these types: `feat`, `fix`, `perf`, `revert`, `docs`, `refactor`, `test`, `build`, `ci`, `chore`, `style`.
* Use the module directory name as the scope when the change is in one module. Example: `fix(<module>): keep the event order during replay`.
* For a breaking change, put `!` after the type or scope, or add a `BREAKING CHANGE:` footer.
* When you squash-merge a pull request, its title becomes the commit message. Keep the title in the same format.

## Releases

* [Release Please](https://github.com/googleapis/release-please) reads the commit messages on `main` to find the next version and to write the changelog. It opens one release pull request, and a merge of that pull request makes the tags and the GitHub releases.
* Do not change `CHANGELOG.md`, `version.txt`, or `.release-please-manifest.json` manually. Release Please changes them.
