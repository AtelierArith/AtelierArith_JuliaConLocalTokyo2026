"""
    RustCrateExample

The `handouts/cffi` material bound through RustCall.jl's **`@rust_crate`**
macro, which reads a Rust crate that lives next to this package
(`deps/vec2_crate`), builds it and defines the generated `Bindings` submodule
while the package is precompiled. There is no `rust\"\"\"...\"\"\"` block and no
`deps/build.jl`.

The crate is ordinary Rust with `#[julia]` on the items to expose:

```rust
#[julia]
pub fn add(x: i64, y: i64) -> i64 { x + y }

#[julia]
pub struct Vec2d { pub x: f64, pub y: f64 }
```

`@rust_crate` binds **concrete** items only — a `#[julia]` item that is generic
over a type parameter is refused — so the monomorphization that
`handouts/rustcall` gets on demand is written out by hand here:

* `mul<T>` stays a private generic Rust function; the crate exports
  `mul_i64`, `mul_f64`, `mul_f32`.
* `Vec2<f64>` and `Vec2<f32>` are the two structs `Vec2d` and `Vec2f`; this
  module layers the public `Vec2{T}` over the two handles.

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

export add, mul, Vec2, components, norm, scale!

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
    mul(x, y)

Call the crate's `mul`: `x * y`, one exported function per scalar type
(`mul_i64`, `mul_f64`, `mul_f32`).

Nothing is promoted, exactly as in the other two handouts: each method demands
the same type for both arguments, so `mul(1.5f0, 2.0)` is a `MethodError`.
"""
mul(x::Integer, y::Integer)::Int64 = Bindings.mul_i64(Int64(x), Int64(y))

mul(x::Float64, y::Float64)::Float64 = Bindings.mul_f64(x, y)

mul(x::Float32, y::Float32)::Float32 = Bindings.mul_f32(x, y)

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
