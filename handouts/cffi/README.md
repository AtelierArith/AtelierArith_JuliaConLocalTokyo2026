# Cffi: Rust structs and scalars called from Julia with Libdl

A minimal example of calling Rust from Julia without any binding generator.
The Julia package and the Rust crate share one directory:

```
handouts/cffi/
├── Project.toml      # Julia package Cffi
├── Cargo.toml        # Rust cdylib crate (+ [[test]] pointing at test/)
├── src/
│   ├── Cffi.jl       # Julia module: dlopen → dlsym → ccall
│   └── lib.rs        # Rust: extern "C" functions + generic Vec2<T>
└── test/
    ├── runtests.jl   # Julia tests (Pkg.test)
    └── rust_api.rs   # Rust integration tests (cargo test)
```

Cargo only looks for `src/lib.rs`, and Julia only for `src/Cffi.jl`, so the two
languages coexist in the same `src/` without interfering. Cargo's default test
directory is `tests/`, but `Cargo.toml` points it at Julia's `test/` instead:

```toml
[[test]]
name = "rust_api"
path = "test/rust_api.rs"
```

`crate-type = ["cdylib", "rlib"]` matters here: `cdylib` is the shared library
Julia loads, `rlib` is what lets the Rust integration test link the crate.

## Scalars: generic Rust, one symbol per type

```rust
#[no_mangle]
pub extern "C" fn add(x: i64, y: i64) -> i64 { x + y }

pub fn mul<T>(x: T, y: T) -> T
where
    T: std::ops::Mul<Output = T>,
{
    x * y
}
```

`mul` is ordinary generic Rust and works for user types too (there is a test
multiplying a `Meters` newtype). The C boundary, however, only sees its
monomorphizations, produced by a small macro:

```rust
macro_rules! mul_api {
    ($t:ty, $name:ident) => {
        #[no_mangle]
        pub extern "C" fn $name(x: $t, y: $t) -> $t { mul(x, y) }
    };
}
mul_api!(i64, mul_i64);
mul_api!(f64, mul_f64);
mul_api!(f32, mul_f32);
```

`#[no_mangle]` names cannot be built from a type parameter, hence the explicit
`$name` at each call site. On the Julia side that becomes three methods:

| Julia call                 | C symbol    | result type |
| -------------------------- | ----------- | ----------- |
| `mul(x::Integer, y)`       | `mul_i64`   | `Int64`     |
| `mul(x::Float64, y)`       | `mul_f64`   | `Float64`   |
| `mul(x::Float32, y)`       | `mul_f32`   | `Float32`   |

Nothing is promoted: `mul(1.5f0, 2.0)` is a `MethodError`, because the C ABI
is monomorphic and Julia's promotion rules live above it.

`crate-type = ["cdylib", "rlib"]`: `cdylib` makes Cargo emit the shared library
Julia loads (`libcffi_add.dylib` on macOS, `libcffi_add.so` on Linux,
`cffi_add.dll` on Windows) under `target/release/`; `rlib` is the Rust library
that lets the integration test in `test/` link against the crate.

## Passing structs: `#[repr(C)]` + an opaque pointer

C has no notion of Julia or Rust types, only bytes and calling conventions, so
a struct crosses the boundary only when **both sides agree on the layout**:

```rust
#[repr(C)]
pub struct Vec2<T> { pub x: T, pub y: T }
```

`repr(C)` makes `Vec2<f64>` 16 bytes / align 8 and `Vec2<f32>` 8 bytes /
align 4, and the crate's tests assert exactly that. Ownership is simple: **Rust
owns the allocation**, Julia holds the pointer.

| Julia type      | Rust type   | symbols      | size |
| --------------- | ----------- | ------------ | ---- |
| `Vec2{Float64}` | `Vec2<f64>` | `vec2_f64_*` | 16 B |
| `Vec2{Float32}` | `Vec2<f32>` | `vec2_f32_*` | 8 B  |

`ccall` cannot return a struct by value (nor take one by value), so the API is
pointer-shaped:

```rust
vec2_f64_new(x, y) -> *mut Vec2<f64>      // Rust allocates
vec2_f64_free(p)                          // Rust deallocates
vec2_f64_norm(p) -> f64
vec2_f64_scale(p, s)                      // mutate in place
vec2_f64_add(a, b, out: *mut Vec2<f64>)   // write into an out-parameter
vec2_f64_x(p) -> f64 / vec2_f64_y(p) -> f64   // field accessors
```

Julia wraps the pointer in a `mutable struct Vec2{T}` and registers a
finalizer, so users never free it by hand:

```julia
mutable struct Vec2{T<:AbstractFloat}
    ptr::Ptr{Cvoid}
end
```

## Generics: `Vec2{T}` needs one C symbol per `T`

`Vec2<f64>` and `Vec2<f32>` are separate, concrete symbols — emitted by the
`vec2_api!` macro in `src/lib.rs`. The Julia type parameter decides both things
at once: which symbol is called (`_ffi(Float32).norm == :vec2_f32_norm`) and how
many bytes are behind the pointer (8 vs 16). Mismatching them is undefined
behaviour, which is why there is no method that mixes `Vec2{Float64}` and
`Vec2{Float32}`.

`ccall` also refuses non-literal types (`expected Type, got a value of type
TypeVar`), so `norm(v::Vec2{T}) where {T} = ccall(..., T, ...)` does not even
compile, and neither does the `@ccall` spelling. The module therefore emits the
few `ccall` bodies per scalar type in a loop over `Cffi._SCALARS`; everything
around them (`show`, dispatch) stays generic. Unsupported scalars fail with a
clear `ArgumentError`:

```julia
julia> Vec2{Float16}(1, 2)
ERROR: ArgumentError: Cffi has no Rust `Vec2<Float16>`; supported scalar types are Float64 and Float32.
```

## Usage

```julia
julia --project=handouts/cffi
```

```julia
julia> using Cffi

julia> Cffi.add(1, 2), Cffi.mul(6, 7)
(3, 42)

julia> Cffi.mul(1.5f0, 2.0f0)
3.0f0

julia> v = Vec2(3.0, 4.0)          # Rust-allocated handle, T = Float64
Vec2{Float64}(3.0, 4.0)

julia> norm(v), components(v)
(5.0, (3.0, 4.0))

julia> w = Vec2{Float32}(3, 4)     # same API, f32 symbols
Vec2{Float32}(3.0f0, 4.0f0)

julia> norm(w + w)
10.0f0
```

The first `using Cffi` runs `cargo build --release` if the shared library is
missing or older than the Rust sources, then loads it in `__init__`. `cargo` is
resolved through [RustToolChain.jl](https://github.com/terasakisatoshi/RustToolChain.jl):
a system `cargo` on `PATH` is preferred, and otherwise the Rust toolchain
supplied by Julia's artifact system is installed and used. In `__init__` the
library is then opened; symbols are resolved lazily through a small cache:

```julia
_handle[] = Libdl.dlopen(library_path())

_sym(name::Symbol) = get!(_symcache, name) do
    Libdl.dlsym(_handle[], name)
end
```

Calling is a plain `ccall` on the resolved pointer:

```julia
ccall(_sym(:mul_i64), Int64, (Int64, Int64), x, y)
ccall(_f(T, :norm), T, (Ptr{Cvoid},), v.ptr)
```

## Tests

```sh
cargo test --manifest-path handouts/cffi/Cargo.toml      # test/rust_api.rs
julia --project=handouts/cffi -e 'using Pkg; Pkg.test()' # test/runtests.jl
```

## Environment variables

| Variable           | Effect                                                    |
| ------------------ | --------------------------------------------------------- |
| `CARGO_TARGET_DIR` | Where Cargo writes `target/` (default `handouts/cffi/target`). |
