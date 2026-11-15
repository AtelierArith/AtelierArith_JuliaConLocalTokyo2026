"""
    RustCrateExample

The `handouts/cffi` material bound through RustCall.jl's **`@rust_crate`**
macro, which reads a Rust crate that lives next to this package
(`deps/vec2_crate`), builds it and defines the generated `Bindings` submodule
while the package is precompiled.

The crate is ordinary Rust with `#[julia]` on the items to expose:

```rust
#[julia]
pub fn add(x: i64, y: i64) -> i64 { x + y }

#[julia]
pub struct Vec2d { pub x: f64, pub y: f64 }
```

`@rust_crate` binds **concrete** items only — a `#[julia]` item that is generic
over a type parameter is refused — so `Vec2<f64>` and `Vec2<f32>` are the two
structs `Vec2d` and `Vec2f`, and this module layers the public `Vec2{T}` over
the two handles.

The one generic item, `mul<T>`, is not bound from the crate. It lives in a
`rust\"\"\"...\"\"\"` block below, where RustCall monomorphizes it on demand for
the argument types of each call, exactly as in `handouts/rustcall`. The two
front doors compose in one package: the crate for the concrete items, a block
for the generic one.

The public API is the one `handouts/cffi` and `handouts/rustcall` expose:
`add`, `mul`, `Vec2`, `components`, `norm`, `scale!` and `+`.
"""
module RustCrateExample

using RustCall

# Scan, build and bind the crate while this package precompiles; `Bindings` is
# the generated module, a submodule of this one. It is not exported: the crate's
# own names (`Vec2d`, `Bindings.add`, ...) are an implementation detail of the
# `Vec2`/`mul` layer below, but they stay reachable for inspection.
@rust_crate joinpath(@__DIR__, "..", "deps", "vec2_crate") submodule="Bindings"

# Only the two handle types are names this module re-exports. Everything else is
# called through `Bindings.`, so this module's `add`/`mul`/`norm` are its own
# functions rather than new methods of the generated ones.
using .Bindings: Vec2d, Vec2f

export add, mul, sub, Vec2, components, norm, scale!

# ---------------------------------------------------------------------------
# Scalars: one method per concrete Rust function.
# ---------------------------------------------------------------------------

"""
    add(x, y) -> Int64

Call the crate's `add`: `x + y` computed with 64-bit integers. Smaller integers
are widened to `Int64` before the call.
"""
add(x::Integer, y::Integer)::Int64 = Bindings.add(Int64(x), Int64(y))

"""
    sub(x, y)

Call the crate's `sub`: `x - y`, one exported function per scalar type
(`sub_i64`, `sub_f64`, `sub_f32`).

This is the concrete route taken as far as it goes: the crate has one
`fn sub<T: Sub<Output = T>>`, but `#[julia]` cannot name `T`, so the crate
writes the three instantiations by hand. Adding a scalar type here means a Rust
function *and* a Julia method; `mul` below is the same generic function written
once, monomorphized on demand.
"""
sub(x::Integer, y::Integer)::Int64 = Bindings.sub_i64(Int64(x), Int64(y))

sub(x::Float64, y::Float64)::Float64 = Bindings.sub_f64(x, y)

sub(x::Float32, y::Float32)::Float32 = Bindings.sub_f32(x, y)

# ---------------------------------------------------------------------------
# The on-demand generic: a `rust"""` block.
#
# `@rust_crate` cannot bind a generic item (a `#[julia]` item needs an `extern
# "C"` entry point with concrete types); `sub` above is that route taken as far
# as it goes. A block keeps `mul` to one Rust function: RustCall registers it as
# generic, specializes it for the argument types of each call, and caches the
# instantiation.
# ---------------------------------------------------------------------------

rust"""
/// `x * y`, monomorphized on demand: the C ABI sees one symbol per scalar type
/// that Julia actually calls.
#[julia]
pub fn mul<T: std::ops::Mul<Output = T>>(x: T, y: T) -> T {
    x * y
}
"""

"""
    mul(x, y)

Call the generic Rust `mul`: `x * y`.

The first call for a scalar type specializes `mul<T>` for it (extractor +
`rustc`), and the instantiation is cached; the Julia method itself only tells
`@rust` how to read the result.

Nothing is promoted, exactly as in the other two handouts: each method demands
the same type for both arguments, so `mul(1.5f0, 2.0)` is a `MethodError`.
"""
mul(x::Integer, y::Integer)::Int64 = @rust mul(Int64(x), Int64(y))::Int64

mul(x::Float64, y::Float64)::Float64 = @rust mul(x, y)::Float64

mul(x::Float32, y::Float32)::Float32 = @rust mul(x, y)::Float32

# A type neither handout binds yet. For `mul` this one line is the whole change:
# RustCall specializes `mul<i16>` on first call. `sub` would need `sub_i16` in
# the crate first — see the test suite.
mul(x::Int16, y::Int16)::Int16 = @rust mul(x, y)::Int16

# ---------------------------------------------------------------------------
# `Vec2{T}`: a thin Julia type over the crate's concrete handles.
# ---------------------------------------------------------------------------

"""
    Vec2(x, y)
    Vec2{T}(x, y)

Handle to a Rust-allocated `Vec2{T}`. The crate has no generic struct, so this
is a Julia type holding the matching concrete handle: `Vec2{Float64}` wraps
`Bindings.Vec2d` (`Vec2<f64>`) and `Vec2{Float32}` wraps `Bindings.Vec2f`
(`Vec2<f32>`). `T` is part of the type, so the two cannot be mixed; `Vec2(x, y)`
defaults to `T = Float64`.

The Rust allocation is released when the wrapped handle is finalized; no manual
`close` is needed.
"""
struct Vec2{T<:AbstractFloat, H}
    handle::H
end

Vec2{Float64}(x::Real, y::Real) =
    Vec2{Float64, Vec2d}(Vec2d(Float64(x), Float64(y)))

Vec2{Float32}(x::Real, y::Real) =
    Vec2{Float32, Vec2f}(Vec2f(Float32(x), Float32(y)))

Vec2(x::Real, y::Real) = Vec2{Float64}(x, y)

# The crate binds two scalar types, so the table that `handouts/rustcall` pushes
# into Rust's `Scalar` trait is a Julia-side check here.
function Vec2{T}(x::Real, y::Real) where {T<:AbstractFloat}
    throw(ArgumentError(
        "RustCrateExample has no `Vec2{$(T)}`; the crate binds Vec2d and Vec2f, " *
        "so the supported scalar types are Float64 and Float32."))
end

"""
    components(v::Vec2{T}) -> (x, y)

Read both fields through the generated accessors on the concrete handle.
"""
components(v::Vec2{T, H}) where {T, H} = (v.handle.x, v.handle.y)

"""
    norm(v::Vec2{T}) -> T

Euclidean norm computed in Rust, with the scalar type of `v`.
"""
norm(v::Vec2{T, H}) where {T, H} = Bindings.norm(v.handle)

"""
    scale!(v::Vec2{T}, s) -> Vec2{T}

Multiply `v` by `s` in place: Rust mutates the allocation behind the handle.
"""
function scale!(v::Vec2{T, H}, s::Real) where {T, H}
    Bindings.scale(v.handle, convert(T, s))
    return v
end

function Base.:+(a::Vec2{T, H}, b::Vec2{T, H}) where {T, H}
    return Vec2{T, H}(Bindings.plus(a.handle, b.handle))
end

function Base.show(io::IO, v::Vec2{T}) where {T}
    x, y = components(v)
    print(io, "Vec2{", T, "}(")
    show(io, x)
    print(io, ", ")
    show(io, y)
    print(io, ")")
    return nothing
end

end # module
