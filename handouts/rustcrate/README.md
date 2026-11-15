# RustCrateExample: the same Rust bound with `@rust_crate`

The third handout of the set. `handouts/cffi` calls Rust through `Libdl` and
`ccall`; `handouts/rustcall` puts the same Rust inside a `rust"""..."""` block.
This one keeps the Rust in a **crate** (`deps/vec2_crate`) and binds it with
RustCall.jl's `@rust_crate` macro, which scans the crate, builds it and defines
the generated `Bindings` submodule while the package is precompiled. There is no
`rust"""` block and no `deps/build.jl`.

```
handouts/rustcrate/
├── Project.toml              # Julia package RustCrateExample (depends on RustCall)
├── src/
│   └── RustCrateExample.jl   # @rust_crate + the Vec2/mul layer
├── deps/vec2_crate/
│   ├── Cargo.toml            # crate-type = ["cdylib"], rustcall_julia_macros 0.7
│   ├── Cargo.lock            # committed, so the macro crate is pinned
│   └── src/lib.rs            # #[julia] functions and structs
└── test/
    └── runtests.jl           # Pkg.test
```

Requires RustCall 0.10.1 or later. `rustcall_julia_macros = "0.7"` comes from
crates.io, so the first build of the crate needs network access (every later
one is cached).

## The crate: `#[julia]` on concrete items

```rust
use rustcall_julia_macros::julia;

#[julia]
pub fn add(x: i64, y: i64) -> i64 { x + y }

#[julia]
pub struct Vec2d { pub x: f64, pub y: f64 }

#[julia]
impl Vec2d {
    #[julia]
    pub fn new(x: f64, y: f64) -> Self { Vec2d { x, y } }
    #[julia]
    pub fn norm(&self) -> f64 { ... }
    #[julia]
    pub fn scale(&mut self, s: f64) { ... }
    #[julia]
    pub fn plus(&self, other: &Vec2d) -> Vec2d { ... }
}
```

`#[julia]` on the impl block **and** on each method is the crate-mode spelling:
everything marked is exposed, everything else stays private. `rust"""` blocks
have the same attribute, so the Rust code is otherwise the same as
`handouts/rustcall`'s.

## Why this crate is concrete, and how the API stays the same

`@rust_crate` binds **concrete** items only: a `#[julia]` item that is generic
over a type parameter is refused, because every bound item needs an
`extern "C"` entry point with concrete arguments. `handouts/rustcall` gets
monomorphization on demand from RustCall; here it is written out:

| `rustcall` (a `rust"""` block) | `rustcrate` (a crate) |
| --- | --- |
| `#[julia] pub fn mul<T: Mul<Output = T>>` | private generic `mul<T>` + `#[julia] pub fn mul_i64 / mul_f64 / mul_f32` |
| `#[derive(JuliaStruct)] pub struct Vec2<T>` | two structs: `Vec2d` (`Vec2<f64>`), `Vec2f` (`Vec2<f32>`) |
| `Vec2{Float32}(3, 4)` is one generic handle type | `Vec2{Float32}` wraps the `Vec2f` handle; `Vec2{T,H}` is the Julia layer |
| unsupported `T` fails in the Rust `Scalar` bound | unsupported `T` fails in the Julia table |

**When the monomorphization happens.** `Bindings.mul_f64` is an ordinary generated
Julia function that calls a symbol this crate already exports: all three
instantiations are built with the crate while the package precompiles, so a call
compiles nothing and carries no `@rust` type annotation. In `handouts/rustcall`
the same call is `@rust mul(x, y)::Float64`, which specializes `mul<T>` for the
argument types on first use and caches the instantiation. Adding `Int32` here is
a Rust function plus a Julia method; there it is the Julia method alone.

So `src/RustCrateExample.jl` adds a thin Julia layer over the generated
handles:

```julia
struct Vec2{T<:AbstractFloat, H}
    handle::H
end

norm(v::Vec2{T, H}) where {T, H} = Bindings.norm(v.handle)
Base.:+(a::Vec2{T, H}, b::Vec2{T, H}) where {T, H} =
    Vec2{T, H}(Bindings.plus(a.handle, b.handle))
```

The public API is the one the other two handouts expose:

| Julia call | Rust |
| --- | --- |
| `add(1, 2)` | `Bindings.add` → `add(i64, i64)` |
| `mul(6, 7)`, `mul(1.5f0, 2.0f0)` | `mul_i64`, `mul_f32` |
| `Vec2(3.0, 4.0)`, `Vec2{Float32}(3, 4)` | `Vec2d`, `Vec2f` allocated by Rust |
| `components(v)`, `norm(v)`, `scale!(v, 2.0)` | accessors and methods of the handle |
| `v + w` | `plus(&self, other: &Vec2d)` → a new handle |
| `finalize(v.handle)` (or GC) | the handle's destructor |

`Vec2{T,H}` means `typeof(v)` shows the handle type (`Vec2{Float64, Vec2d}`),
while `v isa Vec2{Float64}` and dispatch on `Vec2{T}` work as usual. The
generated module stays reachable for inspection: `RustCrateExample.Bindings`,
`Bindings.Vec2d`, `Bindings.add`, …

## What RustCall still does for you

Even on the crate route the boundary is generated, not written: no `dlsym`, no
`ccall`, no finalizer, and the `Vec2d`/`Vec2f` handles carry their destructor,
library image and liveness flag. The borrowed sibling `plus(&self, other:
&Vec2d)` receives the other handle's pointer and is checked (same type, alive,
same image), and the result is boxed and returned by value — the same shapes
`handouts/rustcall` gets, with the crate-mode spelling.

## Usage

```julia
julia --project=handouts/rustcrate
```

```julia
julia> using RustCrateExample

julia> RustCrateExample.add(1, 2), RustCrateExample.mul(6, 7)
(3, 42)

julia> RustCrateExample.mul(1.5f0, 2.0f0)
3.0f0

julia> v = Vec2(3.0, 4.0)
Vec2{Float64}(3.0, 4.0)

julia> norm(v), components(v)
(5.0, (3.0, 4.0))

julia> w = Vec2{Float32}(3, 4)
Vec2{Float32}(3.0f0, 4.0f0)

julia> norm(w + w)
10.0f0
```

The first `using RustCrateExample` builds the crate (Cargo, through the same
toolchain RustToolChain.jl resolves) and caches the library by the crate's
source; later sessions open the cached library and build nothing until the
crate changes. `RustCall.clear_cache()` drops the cache.

## Tests

```sh
julia --project=handouts/rustcrate -e 'using Pkg; Pkg.test()'
```

The crate is ordinary Rust, so it can also carry `#[test]` functions and be
checked with `cargo test --manifest-path handouts/rustcrate/deps/vec2_crate/Cargo.toml`;
the handout's own tests run from Julia and cover the same API as
`handouts/cffi` and `handouts/rustcall`, plus the crate-specific ones (the
handle type behind `Vec2{T}`, and ownership of the handle inside the wrapper).

## The three handouts side by side

| | `cffi` | `rustcall` | `rustcrate` |
| --- | --- | --- | --- |
| Rust lives in | `src/lib.rs` (Cargo crate) | a `rust"""` block | `deps/vec2_crate` (Cargo crate) |
| Julia calls it through | `dlopen` + `ccall` by hand | generated bindings from the block | generated bindings from the crate (`@rust_crate`) |
| Generics | one C symbol per type, by hand | monomorphized on demand | concrete items only, written out |
| Struct | `#[repr(C)]` + opaque pointer | `#[derive(JuliaStruct)]` generic struct | `#[julia]` concrete structs |
| Build | `cargo build --release` on first load | RustCall's cache, from the block | RustCall's cache, from the crate |
