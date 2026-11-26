"""
    Cffi

Minimal Julia wrapper around the Rust crate that lives next to this package
(`Cargo.toml` + `src/lib.rs`), loaded at runtime with `Libdl`.

The crate exports scalar functions

```rust
#[no_mangle]
pub extern "C" fn add(x: i32, y: i32) -> i32 { x + y }

pub fn mul<T>(x: T, y: T) -> T where T: std::ops::Mul<Output = T> { x * y }
```

(`mul` is generic Rust; the C bondary only sees its monomorphizations
`mul_i64`, `mul_f64`, `mul_f32`) and a C-layout *generic* struct

```rust
#[repr(C)]
pub struct Vec2<T> { pub x: T, pub y: T }
```

exposed as one set of symbols per scalar type (`vec2_f64_*`, `vec2_f32_*`),
because C has no generics.

The struct is passed as an **opaque pointer**: Rust allocates it
(`vec2_*_new`), Julia only ever holds the address and calls accessors until a
finalizer invokes `vec2_*_free`. `ccall` cannot return a struct by value, so
fields are read through `vec2_*_x` / `vec2_*_y` and `a + b` is written by Rust
into an out-parameter (`vec2_*_add`).

The type parameter `T` does double duty: it selects the C symbol
(`T = Float32` → `vec2_f32_*`) and it describes the memory layout
(`Vec2<f32>` is 8 bytes, `Vec2<f64>` is 16 bytes). Getting those two in
agreement is the whole game — a `Float32` handle handed to a `vec2_f64_*`
symbol would be undefined behaviour, so the wrapper never allows it.

Set `CARGO_TARGET_DIR` to move Cargo's output directory.
"""
module Cffi

using Libdl
using RustToolChain: cargo

export add, mul, Vec2, components, norm, scale!

const _PKG_ROOT = normpath(joinpath(@__DIR__, ".."))
const _MANIFEST = joinpath(_PKG_ROOT, "Cargo.toml")

_libstem() = Sys.iswindows() ? "cffi_add" : "libcffi_add"
_libext() = Sys.iswindows() ? ".dll" : Sys.isapple() ? ".dylib" : ".so"

"""
    library_path() -> String

Path of the shared library produced by `cargo build --release`.
"""
function library_path()
    target = get(ENV, "CARGO_TARGET_DIR", joinpath(_PKG_ROOT, "target"))
    return joinpath(target, "release", _libstem() * _libext())
end

"""
    _stale(path) -> Bool

`true` when the library is missing or older than the Rust sources, so adding an
exported function to `src/lib.rs` triggers a rebuild on the next `using Cffi`.
"""
function _stale(path::AbstractString)
    isfile(path) || return true
    libtime = mtime(path)
    for src in (joinpath(_PKG_ROOT, "Cargo.toml"), joinpath(_PKG_ROOT, "Cargo.lock"),
                joinpath(_PKG_ROOT, "src", "lib.rs"))
        isfile(src) && mtime(src) > libtime && return true
    end
    return false
end

"""
    build(; force=false) -> String

Run `cargo build --release` for this package and return the library path.
Does nothing when the library already exists and is newer than the Rust
sources, unless `force=true`.

`cargo` comes from `RustToolChain.cargo()`: the system `cargo` is used when it
is on `PATH`, otherwise a Rust toolchain provided by Julia's artifact system is
downloaded and used.
"""
function build(; force::Bool = false)
    path = library_path()
    if force || _stale(path)
        @info "Building the Rust crate with cargo" _MANIFEST
        run(`$(cargo()) build --release --manifest-path $(_MANIFEST)`)
    end
    isfile(path) || error("Expected the Rust shared library at $(path), but it does not exist.")
    return path
end

const _handle = Ref{Ptr{Cvoid}}(C_NULL)
const _symcache = Dict{Symbol, Ptr{Cvoid}}()

"""
    _sym(name::Symbol) -> Ptr{Cvoid}

`dlsym` lookup, cached. Every C symbol is loaded on first use.
"""
function _sym(name::Symbol)
    _handle[] == C_NULL && error("Cffi is not initialized; the Rust library was not loaded.")
    return get!(_symcache, name) do
        Libdl.dlsym(_handle[], name)
    end
end

function __init__()
    _handle[] = Libdl.dlopen(build())
    empty!(_symcache)
    return nothing
end

# ---------------------------------------------------------------------------
# Scalars: generic Rust functions, one C symbol per concrete type.
# ---------------------------------------------------------------------------

"""
    add(x, y) -> Int32

Call the Rust `add` function: `x + y` computed with 32-bit integers.
"""
add(x::Integer, y::Integer)::Int32 = ccall(_sym(:add), Int32, (Int32, Int32), Int32(x), Int32(y))

"""
    mul(x, y)

Call the Rust generic `mul`: `x * y`.

Rust's `mul<T>` is written once, but the C ABI only offers its
monomorphizations, so there is one Julia method per exported scalar type:
`mul(::Int64, ::Int64)`, `mul(::Float64, ::Float64)` and
`mul(::Float32, ::Float32)`. Smaller integers are widened to `Int64`; unlike
Julia's `*`, nothing is promoted, so `mul(1.5f0, 2.0)` is a `MethodError`.
"""
mul(x::Integer, y::Integer)::Int64 = ccall(_sym(:mul_i64), Int64, (Int64, Int64), x, y)

mul(x::Float64, y::Float64)::Float64 =
    ccall(_sym(:mul_f64), Float64, (Float64, Float64), x, y)

mul(x::Float32, y::Float32)::Float32 =
    ccall(_sym(:mul_f32), Float32, (Float32, Float32), x, y)

# ---------------------------------------------------------------------------
# Generic struct: one scalar type -> one set of C symbols.
# ---------------------------------------------------------------------------

"""
    _ffi(::Type{T}) -> NamedTuple

Symbol names exported by the Rust crate for `Vec2{T}`. The macro in
`src/lib.rs` emits exactly this naming scheme.
"""
_ffi(::Type{Float64}) = (new = :vec2_f64_new, free = :vec2_f64_free,
                         norm = :vec2_f64_norm, scale = :vec2_f64_scale,
                         add = :vec2_f64_add, x = :vec2_f64_x, y = :vec2_f64_y)

_ffi(::Type{Float32}) = (new = :vec2_f32_new, free = :vec2_f32_free,
                         norm = :vec2_f32_norm, scale = :vec2_f32_scale,
                         add = :vec2_f32_add, x = :vec2_f32_x, y = :vec2_f32_y)

function _ffi(::Type{T}) where {T}
    return throw(ArgumentError(
        "Cffi has no Rust `Vec2<$(T)>`; supported scalar types are Float64 and Float32."))
end

_f(::Type{T}, field::Symbol) where {T} = _sym(getfield(_ffi(T), field))

"""
Scalar types the Rust crate was monomorphized for.
"""
const _SCALARS = (Float64, Float32)

"""
    Vec2{T}(x, y)
    Vec2(x, y)

Handle to a `Vec2{T}` allocated by Rust (`vec2_f64_new` / `vec2_f32_new`).
`T` is part of the type, so `Vec2{Float32}(1, 2)` and `Vec2{Float64}(1, 2)` are
distinct Julia types that talk to distinct C symbols. `Vec2(x, y)` defaults to
`T = Float64`.

The Rust memory is released by a finalizer that calls the matching
`vec2_*_free`, so no manual `close` is needed.
"""
mutable struct Vec2{T<:AbstractFloat}
    ptr::Ptr{Cvoid}

    function Vec2{T}(ptr::Ptr{Cvoid}) where {T<:AbstractFloat}
        ptr == C_NULL && error("Rust returned a null Vec2{$T} pointer")
        v = new{T}(ptr)
        freeptr = _f(T, :free)  # capture now; the module may be finalized later
        finalizer(obj -> ccall(freeptr, Cvoid, (Ptr{Cvoid},), obj.ptr), v)
        return v
    end
end

Vec2(x::Real, y::Real) = Vec2{Float64}(x, y)

# Fallback for scalar types Rust was not monomorphized for: the specific
# methods below win, and everything else gets an explanatory error from `_ffi`
# instead of an obscure `MethodError`.
Vec2{T}(x::Real, y::Real) where {T<:AbstractFloat} = _ffi(T)

# `ccall` demands *literal* types, so the "obviously generic"
#
#     norm(v::Vec2{T}) where {T} = ccall(_f(T, :norm), T, (Ptr{Cvoid},), v.ptr)
#
# is rejected ("in ccall method definition, expected Type, got a value of type
# TypeVar"), and so is the same thing written with `@ccall`. The generic entry
# points are therefore emitted once per concrete scalar type — the mirror image
# of the duplicated `vec2_f64_*` / `vec2_f32_*` C symbols in `src/lib.rs`.
# Note that only the method *body* is duplicated: `show` and dispatch stay
# generic.
for T in _SCALARS
    @eval begin
        Vec2{$T}(x::Real, y::Real) =
            Vec2{$T}(ccall(_f($T, :new), Ptr{Cvoid}, ($T, $T), x, y))

        norm(v::Vec2{$T}) = ccall(_f($T, :norm), $T, (Ptr{Cvoid},), v.ptr)

        components(v::Vec2{$T}) =
            (ccall(_f($T, :x), $T, (Ptr{Cvoid},), v.ptr),
             ccall(_f($T, :y), $T, (Ptr{Cvoid},), v.ptr))

        function scale!(v::Vec2{$T}, s::Real)
            ccall(_f($T, :scale), Cvoid, (Ptr{Cvoid}, $T), v.ptr, s)
            return v
        end

        function Base.:+(a::Vec2{$T}, b::Vec2{$T})
            out = Vec2{$T}(zero($T), zero($T))  # Julia asks Rust for the destination...
            ccall(_f($T, :add), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
                  a.ptr, b.ptr, out.ptr)
            return out
        end
    end
end

function Base.show(io::IO, v::Vec2{T}) where {T}
    x, y = components(v)
    print(io, "Vec2{", T, "}(")
    show(io, x)
    print(io, ", ")
    show(io, y)
    return print(io, ")")
end

@doc """
    norm(v::Vec2{T}) -> T

Euclidean norm computed in Rust (`vec2_*_norm`) with the scalar type of `v`.
""" norm

@doc """
    components(v::Vec2{T}) -> (x, y)

Read both fields through the Rust accessors `vec2_*_x` / `vec2_*_y`, since
`ccall` cannot return a struct by value.
""" components

@doc """
    scale!(v::Vec2{T}, s) -> Vec2{T}

Multiply `v` by `s` in place: Rust mutates the allocation through the pointer.
""" scale!

end # module
