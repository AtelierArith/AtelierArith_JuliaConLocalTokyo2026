# WithPyO3: one PyO3 extension, called from Julia and from Python

The fourth handout of the set. `handouts/cffi` calls Rust through `Libdl` and
`ccall`; `handouts/rustcall` puts it inside a `rust"""` block; `handouts/rustcrate`
keeps it in a crate with `#[julia]`. This one keeps it in a crate written for
**PyO3 only** — `#[pyfunction]`, `#[pyclass]`, `#[pymethods]`, `#[pymodule]`, no
`#[julia]`, no `pub` — and RustCall binds it **without changing it**:

```julia
@rust_crate joinpath(@__DIR__, "..", "deps", "vec2_pyo3") submodule="Bindings" pyo3_host=true
```

`pyo3_host=true` builds the crate as the Python extension it already is, imports
it with [PythonCall](https://github.com/JuliaPy/PythonCall.jl), and calls the
imported module. The point of the handout is that **the same built extension
serves both hosts**: `WithPyO3.pymodule()` hands back the imported Python
module, so a test can call `vec2_pyo3.add(2, 3)` in Python syntax after calling
`add(2, 3)` in Julia syntax.

```
handouts/withpyo3/
├── Project.toml              # Julia package WithPyO3 (RustCall, PythonCall)
├── pyproject.toml            # Python package built by uv + maturin
├── uv.lock                   # committed, so the Python build is pinned
├── src/
│   ├── WithPyO3.jl           # @rust_crate pyo3_host=true + Julia sugar
│   └── with_pyo3/
│       └── __init__.py       # re-exports the compiled extension's API
├── deps/vec2_pyo3/
│   ├── Cargo.toml            # cdylib, pyo3 0.29 extension-module
│   ├── Cargo.lock            # committed, so pyo3 is pinned
│   └── src/lib.rs            # #[pyfunction] / #[pyclass] / #[pymodule]
└── test/
    ├── runtests.jl           # Julia API + Python-side calls on the same module
    └── test_with_pyo3.py     # the Python package's own tests
```

Requires RustCall 0.10.1 or later and a Rust toolchain. The crate is built on
the **first call**, not on `using`: a Python interpreter may not be started
while a package precompiles, so the generated module records the crate path and
starts Python lazily. PythonCall installs its own interpreter through CondaPkg
on first use (tab-completion and `Pkg.instantiate()` will do it).

## The crate: written for Python, unchanged for Julia

```rust
use pyo3::prelude::*;

#[pyfunction]
fn add(x: i32, y: i32) -> i32 { x + y }

#[pyclass]
struct Vec2 {
    #[pyo3(get, set)] x: f64,
    #[pyo3(get, set)] y: f64,
}

#[pymethods]
impl Vec2 {
    #[new] fn new(x: f64, y: f64) -> Self { Vec2 { x, y } }
    fn norm(&self) -> f64 { ... }
    fn scale(&mut self, s: f64) { ... }
    fn plus(&self, other: &Vec2) -> Vec2 { ... }
}

#[pymodule]
fn vec2_pyo3(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_function(wrap_pyfunction!(add, m)?)?;
    m.add_class::<Vec2>()?;
    Ok(())
}
```

What the attributes mean on the Julia side:

| PyO3 | Julia |
| --- | --- |
| `#[pyfunction]` | a function of the generated module |
| `#[pyclass]` | a Julia type holding the Python object |
| `#[pymethods]` | Julia functions taking the object first (`norm(v)`) |
| `#[new]` | the constructor, `Vec2(3.0, 4.0)` |
| `#[pyo3(get, set)]` | properties, `v.x` and `v.x = 1.0` |
| `#[pymodule]` | the module Python imports; the list of what exists |

Nothing in `deps/vec2_pyo3` mentions Julia or RustCall: no `#[julia]`, no
`rustcall_julia_macros`, no `pub`. PyO3's initializer is the whole API, which is
why this path reaches items the C-ABI wrapper cannot (`not_public`, `Py<...>`,
`Python<'_>`).

## From Julia, and from Python, in one process

```julia
julia> using WithPyO3

julia> WithPyO3.add(1, 2), WithPyO3.mul(6, 7)
(3, 42)

julia> v = Vec2(3.0, 4.0); norm(v), components(v)
(5.0, (3.0, 4.0))

julia> scale!(v, 2.0); components(v)
(6.0, 8.0)

julia> py = WithPyO3.pymodule();

julia> PythonCall.pyconvert(Int, py.add(2, 3))          # the same `add`
5

julia> PythonCall.pyconvert(Float64, py.Vec2(3.0, 4.0).norm())
5.0
```

The Julia API is the one the other handouts expose — `add`, `mul`, `Vec2`,
`components`, `norm`, `scale!`, `+` — with one exception: the crate is a Python
extension, so it is **concrete** like `handouts/rustcrate`. `mul` has three
registered functions (`mul_i64`, `mul_f64`, `mul_f32`) and `Vec2` is `f64` only.
The type-parameter story belongs to `handouts/rustcall` (on demand) and
`handouts/rustcrate` (written out).

## What the host path changes

| | native wrapper (`handouts/rustcrate`) | Python host (this handout) |
| --- | --- | --- |
| Generated crate | a wrapper crate calls the `pub` items | none; the extension is built and imported |
| What is reachable | `pub`, Python-free signatures | everything `#[pymodule]` registers |
| Python at run time | not needed | PythonCall's interpreter |
| Object lifetime | Julia's finalizer drops the Rust value | owned by Python |
| Build | with the crate, at precompile | on first call, into RustCall's cache |

## From Python, with uv

The same crate is also a normal Python package. `pyproject.toml` points
maturin at `deps/vec2_pyo3/Cargo.toml`; uv builds and installs the extension
as `with_pyo3.vec2_pyo3`, and `src/with_pyo3/__init__.py` re-exports its names.

```sh
cd handouts/withpyo3
uv sync
uv run python -c 'from with_pyo3 import Vec2, add; print(add(2, 3), Vec2(3, 4).norm())'
```

```
5 5.0
```

The Rust source is shared: changing `deps/vec2_pyo3/src/lib.rs` affects both
`uv sync` (Python) and `Pkg.test()` (Julia). There is no copy of the crate in
the Python package.

## Tests

```sh
julia --project=handouts/withpyo3 -e 'using Pkg; Pkg.test()'
uv run pytest
```

The Julia tests cover the API; the last two testsets are the point of the
handout: they take `pymodule()` and call the *same* functions and the *same*
class with Python syntax, so a binding that only worked in Julia would fail
there.

`.CondaPkg/` is PythonCall's environment (created on first use) and is ignored.

## The four handouts side by side

| | `cffi` | `rustcall` | `rustcrate` | `withpyo3` |
| --- | --- | --- | --- | --- |
| Rust lives in | Cargo crate | `rust"""` block | Cargo crate | Cargo crate, PyO3-only |
| Bound by | `dlopen` + `ccall` by hand | generated bindings | `@rust_crate` | `@rust_crate … pyo3_host=true` |
| Generic item | one symbol per type | monomorphized on demand | `mul` in a block, `sub` written out | concrete only |
| Struct | `#[repr(C)]` + pointer | `#[derive(JuliaStruct)]` | `#[julia]` concrete structs | `#[pyclass]` |
| Python | — | — | — | the crate *is* the Python extension |
