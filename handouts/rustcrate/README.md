# RustCrateExample: the same Rust bound with `@rust_crate`

The third handout of the set. `handouts/cffi` calls Rust through `Libdl` and
`ccall`; `handouts/rustcall` puts the same Rust inside a `rust"""..."""` block.
This one keeps most of the Rust in a **crate** (`deps/vec2_crate`) and binds it
with RustCall.jl's `@rust_crate` macro, which scans the crate, builds it and
defines the generated `Bindings` submodule while the package is precompiled. One
item is different: `mul<T>` is generic, which `@rust_crate` cannot bind, so it
lives in a small `rust"""` block in the same package — the two front doors
compose. There is no `deps/build.jl`.

```
handouts/rustcrate/
├── Project.toml              # Julia package RustCrateExample (depends on RustCall)
├── src/
│   └── RustCrateExample.jl   # @rust_crate + a rust""" block for mul + Vec2 layer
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
pub fn add(x: i32, y: i32) -> i32 { x + y }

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

## Concrete items in the crate, one generic item in a block

`@rust_crate` binds **concrete** items only: a `#[julia]` item that is generic
over a type parameter is refused, because every bound item needs an
`extern "C"` entry point with concrete arguments. This handout shows both ways
of dealing with that, on the same Rust function shape:

* **`sub` — write the instantiations out.** The crate keeps one private
  `fn sub<T: Sub<Output = T>>` and exports `#[julia] sub_i64`, `sub_f64`,
  `sub_f32`; Julia calls `Bindings.sub_f64(x, y)`.
* **`mul` — move the generic item to a `rust"""` block.** One
  `#[julia] pub fn mul<T: Mul<Output = T>>` in the block; RustCall
  monomorphizes it on demand, and Julia calls `@rust mul(x, y)::Float64`.

| | `sub` (crate) | `mul` (block) |
| --- | --- | --- |
| Rust source | private generic + three `#[julia]` wrappers | one generic `#[julia]` function |
| Julia call | `Bindings.sub_f64(x, y)` | `@rust mul(x, y)::Float64` |
| When it compiles | with the crate, at precompile | on first call per scalar type |
| A new scalar type | a Rust function **and** a Julia method | a Julia method only |

The library types are concrete for the same reason: `Vec2d` (`Vec2<f64>`) and
`Vec2f` (`Vec2<f32>`) are two structs, a generic struct being unboundable from a
crate, and `src/RustCrateExample.jl` layers `Vec2{T}` over the two handles. The
test suite pins the difference above: `mul(Int16(6), Int16(7))` returns `Int16`
(the `i16` instantiation exists because one Julia method asked for it), while
`sub(Int16(6), Int16(7))` widens to `Int64`, because the crate lists no `i16`
wrapper.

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
| `add(1, 2)` | `Bindings.add` → `add(i32, i32)` |
| `mul(6, 7)`, `mul(1.5f0, 2.0f0)` | `mul<T>` in the block, monomorphized on demand |
| `sub(6, 7)`, `sub(1.5f0, 2.0f0)` | `sub_i64`, `sub_f32` from the crate |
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

julia> RustCrateExample.add(1, 2), RustCrateExample.sub(6, 7)
(3, -1)

julia> RustCrateExample.mul(1.5f0, 2.0f0)   # first call: specializes mul<f32>
3.0f0

julia> RustCrateExample.mul(Int16(6), Int16(7))
Int16(42)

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
toolchain RustToolChain.jl resolves) and compiles the `rust"""` block, caching
each library by its source; later sessions open the cached libraries and build
nothing until the crate or the block changes. `RustCall.clear_cache()` drops the
cache.

## Tests

```sh
julia --project=handouts/rustcrate -e 'using Pkg; Pkg.test()'
```

The crate is ordinary Rust, so it can also carry `#[test]` functions and be
checked with `cargo test --manifest-path handouts/rustcrate/deps/vec2_crate/Cargo.toml`;
the handout's own tests run from Julia and cover the same API as
`handouts/cffi` and `handouts/rustcall`, plus the crate-specific ones (the
handle type behind `Vec2{T}`, ownership of the handle inside the wrapper, and
the `mul`-on-demand / `sub`-by-hand difference).

## The three handouts side by side

| | `cffi` | `rustcall` | `rustcrate` |
| --- | --- | --- | --- |
| Rust lives in | `src/lib.rs` (Cargo crate) | a `rust"""` block | `deps/vec2_crate` (Cargo crate) |
| Julia calls it through | `dlopen` + `ccall` by hand | generated bindings from the block | generated bindings from the crate (`@rust_crate`) |
| Generics | one C symbol per type, by hand | monomorphized on demand | `mul` on demand in a block; `sub` written out |
| Struct | `#[repr(C)]` + opaque pointer | `#[derive(JuliaStruct)]` generic struct | `#[julia]` concrete structs |
| Build | `cargo build --release` on first load | RustCall's cache, from the block | RustCall's cache, from the crate |
