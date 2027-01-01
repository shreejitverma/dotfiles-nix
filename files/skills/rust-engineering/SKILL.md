---
name: rust-engineering
description: Writing, testing, reviewing, and starting Rust projects - ownership and API design, error handling, unsafe and concurrency rules, async pitfalls, hot-path performance, the RED gate for bug fixes, property, snapshot, fuzz, mutation, Miri, and loom testing, supply-chain checks, and a ready project template. Use when writing or reviewing Rust, adding or repairing Rust tests, choosing a crate or cargo tool, creating a new Rust project, or making a Rust program faster.
---

# Rust engineering

The repository's own rules come first: read `Cargo.toml` (lints, edition, `rust-version`), `rust-toolchain.toml`, `deny.toml`, and the CI workflow before applying anything here.

## Everyday loop

```sh
bacon clippy                                    # recheck on save
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo fmt --all --check
cargo test --workspace --locked                 # unit, integration, and doc tests
RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps
```

Run the tests of the crate you changed first (`cargo test -p <crate> <filter>`), then the workspace.
Use the features CI uses; `cargo hack check --each-feature --no-dev-deps` finds combinations that do not compile.

`cargo nextest run` isolates every test in its own process, retries flakes, and finds slow ones, but it never runs doc tests (`cargo test --doc` does).
It also repeats setup that tests share through a `static`: on quantkernel's 6,462 tests it had finished under half after ten minutes, when `cargo test` needed under 18 for all of them, so measure before switching a repository to it.

## Design

- Make illegal states unrepresentable: enums over flags, newtypes over bare `f64` and `String`, typestate only when misuse is likely.
- Parse at the boundary into validated types; the interior then needs no checks.
- Take `&str`, `&[T]`, `&Path`, or `impl AsRef`/`IntoIterator`; return owned values or iterators. Do not take `&String` or `&Vec<T>`.
- A `clone()` that only silences the borrow checker usually marks the wrong owner; fix the ownership, or say why the copy is cheap.
- Prefer generics in libraries and hot paths, `dyn Trait` where dispatch is cold and compile time or binary size matters.
- Keep `pub` minimal (`pub(crate)` first), mark growing public enums and structs `#[non_exhaustive]`, and run `cargo semver-checks` before publishing.

## Errors

- Libraries return a typed error (`thiserror` or hand-written); applications add context (`anyhow`).
- No `unwrap`, `expect`, `panic!`, slice indexing, or integer `as` on a path that outside input can reach. `expect` is for invariants, and its message says why it holds.
- Never drop a `Result`: `let _ =` and `.ok()` need a reason in a comment.
- Money, sizes, and sequence numbers use `checked_*`, `saturating_*`, or `try_from`: release builds wrap silently.
- Compare floats with a stated tolerance, and handle NaN explicitly (`total_cmp` for sorting).

## Unsafe

- Default to `unsafe_code = "forbid"` in `[workspace.lints.rust]`. Where unsafe is needed, isolate it in one small module behind a safe API.
- Every `unsafe` block carries a `// SAFETY:` comment naming the invariant and who upholds it.
- Run its tests under Miri: `cargo +nightly miri test -p <crate>`. Miri cannot run most FFI; use `cargo +nightly careful test` or a sanitizer there.

## Concurrency and async

- Prefer ownership transfer (channels) over shared state; keep lock scopes small and lock order documented.
- Never hold a `std::sync` guard across `.await`, and never block an async worker: use `spawn_blocking` for CPU or file work.
- Every spawned task has an owner that joins it, sees its error, and can cancel it. Every `select!` branch must be cancellation safe.
- Bound every queue, and say what happens when it fills.
- Justify each atomic ordering in a comment; check lock-free code with `loom`. `tokio-console` shows stuck tasks.

## Tests

For a bug fix, first write a test that runs and fails for the reported reason, then fix it.

| Need | Tool |
|---|---|
| Invariants over many inputs | `proptest` |
| Large or structured output | `insta`, reviewed with `cargo insta review` |
| Parsers and decoders | `cargo +nightly fuzz run <target>` |
| Do the tests catch bugs | `cargo mutants -p <crate> --in-diff <diff>` |
| Untested code | `cargo llvm-cov --workspace --html` |
| Undefined behavior | `cargo +nightly miri test` |
| Thread interleavings | `loom` |
| Oldest supported compiler | `cargo msrv verify` |

Inject time, randomness, and I/O; a test that sleeps or reads the wall clock will flake.
Coverage shows what ran, not what was proved; use mutants on the code that matters.

## Dependencies

- Before adding a crate, check the standard library, its maintenance, its `unsafe`, and its tree (`cargo tree -e normal`).
- `cargo deny check` covers advisories, licenses, duplicates, and sources; `cargo machete` finds unused dependencies.
- Commit `Cargo.lock`, pass `--locked` in CI, and turn off default features you do not use.

## Performance

Follow the `perf-loop` skill: measure, change one thing, measure again, always on a release build.

- Profile with `samply record ./target/release/<bin>` or `cargo flamegraph`; set `debug = "line-tables-only"` in a profiling profile so frames have names.
- Benchmark with `criterion` or `divan` for functions and `hyperfine` for whole commands; wrap inputs and outputs in `black_box`.
- Usual wins, in order: a better algorithm, fewer allocations (`with_capacity`, reuse, borrowing), contiguous data, no lock on the hot path, then `lto` and `codegen-units = 1`.
- `cargo asm` shows whether a loop vectorized or a bounds check stayed; `cargo bloat` shows what fills the binary.
- Slow builds: `cargo build --timings` first. `sccache` is installed but not enabled, because it saved only about 10 percent on a clean quantkernel build and slows the first one.

## New project

```sh
cargo generate --path ~/github/dotfiles-nix/files/skills/rust-engineering/template --name <name>
cd <name> && cargo generate-lockfile
```

Commit the generated `Cargo.lock` with the first commit: the template's CI and the `--locked` commands above fail without it.
The template is an edition 2024 library and binary with strict lints, `deny.toml`, and CI for format, lint, tests, and docs.
Split it into a workspace when a second crate has a real reason to exist, such as a separate compile unit, publish unit, or unsafe boundary.

## Cross builds

`cargo zigbuild --target x86_64-unknown-linux-gnu --release` builds Linux binaries on this Mac without Docker.
Run them in a container before claiming they work.
`rust-setup` (on `PATH`) installs or repairs the toolchains, components, targets, and tools.
