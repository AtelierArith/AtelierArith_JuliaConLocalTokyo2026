# Let's call Rust from Julia

JuliaCon Local Tokyo 2026 — slides and handouts for the talk by Satoshi Terasaki.

- **Published site:** [https://atelierarith.github.io/AtelierArith_JuliaConLocalTokyo2026/](https://atelierarith.github.io/AtelierArith_JuliaConLocalTokyo2026/)
- **Slides:** [slide/slide.qmd](slide/slide.qmd) ([HTML on GitHub Pages](https://atelierarith.github.io/AtelierArith_JuliaConLocalTokyo2026/slide/slide.html))

## Description

**JP)** RustCall.jl という Rust の資源を Julia から呼び出すパッケージを作成しました．簡単な使い方から，実用に耐える例を紹介します．

**EN)** I developed [RustCall.jl](https://github.com/atelierarith/RustCall.jl), a Julia package that lets you use Rust libraries and functionality directly from Julia. This talk covers the basics and practical examples.

## Handouts

Runnable examples that follow the talk (step 1 → 4):

| Step | Directory | Contents |
| --- | --- | --- |
| 1 | [handouts/cffi](handouts/cffi) | Call a shared library with `dlopen` / `dlsym` / `ccall` |
| 2 | [handouts/rustcall](handouts/rustcall) | Same API in a `rust"""` block |
| 3 | [handouts/rustcrate](handouts/rustcrate) | Rust in a crate with `@rust_crate` |
| 4 | [handouts/withpyo3](handouts/withpyo3) | Call a PyO3 crate as-is, without `#[julia]` |

Each handout has its own README with build and test instructions.

## Repository layout

```
├── index.qmd          # Website landing page
├── slide/slide.qmd    # Reveal.js slide deck
├── handouts/          # Julia + Rust (and PyO3) examples
├── _quarto.yml        # Quarto website config
└── styles/style.css   # Site styles
```

## Preview locally

Install [Quarto](https://quarto.org/), then from the repository root:

```sh
quarto preview
```

Open the URL Quarto prints (typically `http://localhost:XXXX`) to browse the site and slides.

To render without a live preview:

```sh
quarto render
```

## Related package

- [RustCall.jl](https://github.com/atelierarith/RustCall.jl)
