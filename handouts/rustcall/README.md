# RustCallExample: Rust structs and scalars called from Julia with RustCall.jl

The `handouts/cffi` example, rebuilt on [RustCall.jl](https://github.com/atelierarith/RustCall.jl):
the same Rust code and the same Julia API, but none of the plumbing. There is no
`dlopen` / `dlsym`, no `ccall`, no symbol table per scalar type, no finalizer and
no build step to write:

```
handouts/rustcall/
├── Project.toml      # Julia package RustCallExample (depends on RustCall)
├── src/
│   └── RustCallExample.jl   # rust"""...""" block + Julia-side sugar
└── test/
    └── runtests.jl   # Pkg.test
```

Requires RustCall 0.10.1 or later (`Project.toml` pins it): a generic struct's
borrowed sibling argument (`other: &Vec2<T>`) and its `Self`-returning method
are what keep `.ptr` out of this handout.

The Rust source lives *inside* `src/RustCallExample.jl` as a `rust"""..."""` block.
RustCall parses it, generates the Julia bindings while the package precompiles,
compiles the code to a shared library, caches it by source hash and opens it in
the module's `__init__`:

```
Rust block ──► rustcall-extract ──► rustc ──► <depot>/scratchspaces/.../cache-v2
   │                                                │
   └──► Julia bindings (generated, precompiled) ─────┘
```

Nothing is written into the package, and `handouts/rustcall` has no `deps/`
directory, no `build.jl` and no `target/`.

## What the two handouts share

| | `cffi` | `rustcall` |
| --- | --- | --- |
| Rust source | `src/lib.rs` (a Cargo crate) | a `rust"""..."""` block in `src/RustCallExample.jl` |
| Julia source | `src/Cffi.jl` | `src/RustCallExample.jl` |
| Calling path | `Libdl.dlopen` → `dlsym` → `ccall` | generated bindings, resolved by RustCall |
| Build | `cargo build --release` on first `using` | RustCall's artifact cache on first `using` |
| Public API | `add`, `mul`, `Vec2`, `components`, `norm`, `scale!`, `+` | identical |
| Rust tests | `test/rust_api.rs` (`cargo test`) | none — see [Tests](#tests) |

## Scalars: one generic Rust function, no wrapper macro

```rust
#[julia]
pub fn add(x: i64, y: i64) -> i64 { x + y }

#[julia]
pub fn mul<T: std::ops::Mul<Output = T>>(x: T, y: T) -> T { x * y }
```

`cffi` needed `#[no_mangle] extern "C" fn` wrappers and a `mul_api!` macro to
turn `mul<T>` into `mul_i64`, `mul_f64`, `mul_f32`, because C has no generics and
`#[no_mangle]` names cannot be built from a type parameter. Here the macro is
gone: RustCall registers `mul` as generic and **monomorphizes it on demand**,
compiles each instantiation once and caches it. `add` needs no `#[no_mangle]`
`extern "C"` either — `#[julia]` is the whole annotation.

The Julia side still spells one method per scalar type, because the C ABI is
monomorphic and this handout does not want promotion:

```julia
mul(x::Integer, y::Integer)::Int64   = @rust mul(Int64(x), Int64(y))::Int64
mul(x::Float64, y::Float64)::Float64 = @rust mul(x, y)::Float64
mul(x::Float32, y::Float32)::Float32 = @rust mul(x, y)::Float32
```

```julia
julia> mul(6, 7), mul(Int32(6), Int32(7))   # both use the i64 instantiation
(42, 42)

julia> mul(1.5f0, 2.0)                       # nothing is promoted
ERROR: MethodError: no method matching mul(::Float32, ::Float64)
```

`@rust` is an explicit C-ABI-shaped call: the return type after `::` is what
tells Julia how to read the result. `RustCall.call_generic_function("mul", x, y)`
does the same dynamically when the type is not known at compile time.

**When the monomorphization happens.** The Julia method passes the arguments;
RustCall reads `T` from their types, specializes `mul<T>` for it (extractor +
`rustc`), and caches that instantiation — on the first call, per scalar type.
This is the difference `handouts/rustcrate` cannot reproduce: `@rust_crate`
binds concrete items only, so that handout writes `mul_i64` / `mul_f64` /
`mul_f32` in Rust and calls `Bindings.mul_f64(x, y)`, a generated function that
names a symbol the crate already exports. Adding a scalar type here is one
Julia method; there it is a Rust function plus a Julia method, and nothing is
compiled at call time.

## Passing structs: `#[derive(JuliaStruct)]`

```rust
#[derive(JuliaStruct)]
pub struct Vec2<T> { pub x: T, pub y: T }

#[julia]
impl<T: Scalar> Vec2<T> {
    pub fn new(x: T, y: T) -> Self { Vec2 { x, y } }
    pub fn norm(&self) -> T { ... }
    pub fn scale(&mut self, s: T) { ... }
    pub fn plus(&self, other: &Vec2<T>) -> Vec2<T> { ... }
}
```

`cffi` had to hand-write `#[repr(C)]`, seven `extern "C"` symbols per scalar
type (`vec2_*_new`, `_free`, `_norm`, `_scale`, `_add`, `_x`, `_y`), a
`mutable struct Vec2` holding a `Ptr{Cvoid}`, and a finalizer. RustCall's
`#[derive(JuliaStruct)]` generates all of it from the definition: a Julia handle
type per instantiation, the constructor, field getters **and setters**, one
Julia method per `pub fn`, and a finalizer that calls the Rust destructor of the
image that allocated the object.

| Julia call | Rust |
| --- | --- |
| `Vec2(3.0, 4.0)` | `Vec2<f64>` allocated by Rust, default `T = Float64` |
| `Vec2{Float32}(3, 4)` | `Vec2<f32>` |
| `v.x`, `v.y` | generated accessors (also assignable: `v.x = 1.0`) |
| `norm(v)`, `scale(v, 2.0)` | generated methods for `impl<T> Vec2<T>` |
| `finalize(v)` (or GC) | destructor of the allocating image |

**A borrowed sibling, and a result by value.** `Vec2::plus` takes
`other: &Vec2<T>` and returns `Vec2<T>`:

```rust
pub fn plus(&self, other: &Vec2<T>) -> Vec2<T> {
    Vec2 { x: self.x + other.x, y: self.y + other.y }
}
```

```julia
Base.:+(a::Vec2{T}, b::Vec2{T}) where {T} = plus(a, b)
```

No `.ptr` appears in the signature, and there is no out-parameter: `cffi` wrote
`a + b` into a caller-provided `out` because `ccall` cannot return a struct by
value, while RustCall's wrapper boxes the result and hands Julia a new handle of
the same instantiation. Julia refuses to start the call when the two handles are
not that instantiation, when either has been finalized, or when a `&mut` borrow
would overlap the receiver or another argument.

The `Vec2(x, y)` default constructor is the one method this package defines
itself. RustCall 0.10.1 infers a generic struct's parameters from a bare
`Vec2(x, y)` call (`Vec2(1, -1)` would be `Vec2{Int64}`); the wrapper restores
`cffi`'s `T = Float64` default instead:

```julia
Vec2(x::Real, y::Real) = Vec2{Float64}(x, y)
```

## Generics: `Vec2{T}` is a real Julia type, one instantiation at a time

The type parameter does double duty, exactly as before: it selects the
monomorphized Rust code and it is the Julia handle type. RustCall compiles
`Vec2<f64>` and `Vec2<f32>` on first use and records which library image each
object came from, so a `Vec2{Float32}` cannot be fed to `f64` code and a `+`
across the two is a `MethodError`:

```julia
julia> v = Vec2(3.0, 4.0); f = Vec2{Float32}(3, 4);

julia> norm(v), norm(f)
(5.0, 5.0f0)

julia> v + f
ERROR: MethodError: no method matching +(::Vec2{Float64}, ::Vec2{Float32})
```

`cffi` enforced this with `_SCALARS` / `_ffi(T)` and a table of symbol names, and
answered an unsupported `T` with a hand-written `ArgumentError`. RustCall has no
such table: the Rust `Scalar` trait that `impl<T: Scalar> Vec2<T>` requires is
the only gate, so `Vec2{Float16}(1, 2)` fails in the monomorphizer — naming this
struct and the Julia types it can specialize for (RustCall 0.10.1):

```
ERROR: Rust `Vec2{Float16}` cannot be instantiated: no Rust spelling for the
Julia type Float16. RustCall can specialize a generic item for Bool, Cstring,
Float32, Float64, Int16, Int32, Int64, Int8, String, UInt16, UInt32, UInt64,
UInt8, or for a parametric type whose parameters are among them; ...
```

`cffi` still says it more briefly, because it knows the whole list up front.
RustCall asks Rust, and only knows what the trait bounds and the type table say.

## Ownership is checked

`cffi` hands out a raw `Ptr{Cvoid}`: using a finalized handle is a
use-after-free. A RustCall handle carries its destructor, its library image and
a liveness flag, so the same mistake is an exception:

```julia
julia> v = Vec2(3.0, 4.0); finalize(v); norm(v)
ERROR: RustCall.RustError: attempted to use a freed Vec2 object: its finalizer
has already released the Rust allocation
```

Julia also keeps the receiver rooted for the duration of a call (`GC.@preserve`
in the generated method), so a temporary like `norm(Vec2(3.0, 4.0))` cannot be
collected mid-call. The freed-handle check is part of the test suite.

## Usage

```julia
julia --project=handouts/rustcall
```

```julia
julia> using RustCallExample

julia> RustCallExample.add(1, 2), RustCallExample.mul(6, 7)
(3, 42)

julia> RustCallExample.mul(1.5f0, 2.0f0)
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

The first `using RustCallExample` compiles the Rust block (via RustCall's
`rustcall-extract` and `rustc`, using the toolchain from RustToolChain.jl —
`PATH` first, Julia artifacts otherwise) and caches the library by source hash.
Later sessions open the cached library and compile nothing until the Rust
source changes; `RustCall.clear_cache()` drops the cache.

## Tests

```sh
julia --project=handouts/rustcall -e 'using Pkg; Pkg.test()'
```

There is no `cargo test` counterpart. The Rust code is a block inside the Julia
module rather than a crate, so the compiler runs as part of `Pkg.test` and every
Rust-side property is asserted from Julia — including the two that `cffi` tested
with `size_of`/`align_of` (that the `f64` and `f32` instantiations are distinct
types) and the ownership checks above. If you want `cargo test` for the Rust
side, move the block into a crate and bind it with `@rust_crate`; that is the
`handouts/cffi` layout, with RustCall on top.

## Environment variables

| Variable | Effect |
| --- | --- |
| `JULIA_DEBUG=RustCall` | Verbose build and binding diagnostics. |
| `RUSTCALL_EXTRACT` | Path to a `rustcall-extract` binary to use instead of the built one. |
