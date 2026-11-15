"""
    RustCallExample

The `handouts/cffi` example rebuilt on top of RustCall.jl: the same Rust code
and the same public API, but no hand-written `dlopen`/`dlsym`/`ccall`/finalizer.

The Rust source lives *inside this file* as a `rust\"\"\"...\"\"\"` block. RustCall
detects the items in it, generates the Julia bindings while the package is
precompiled, compiles the Rust to a shared library, caches it by source hash and
loads it in the module's `__init__`. Nothing is written next to the package and
no `build.jl` is needed.

What crosses the boundary is the same two shapes as in `cffi`:

* scalars — `add`, and the generic Rust `mul<T>`, monomorphized on demand for
  each Julia argument type instead of by a hand-written `mul_api!` macro;
* a generic struct — `#[derive(JuliaStruct)] pub struct Vec2<T>`, whose
  constructor, field accessors, methods and destructor RustCall generates per
  instantiation (`Vec2{Float64}`, `Vec2{Float32}`, ...).

The type parameter `T` still does double duty: it selects the monomorphized Rust
code and it describes the Julia handle type, so a `Vec2{Float32}` can never be
fed to the `f64` code.

See the package `README.md` for a side-by-side comparison with `cffi`.
"""
module RustCallExample

using RustCall

export add, mul, Vec2, components, norm, scale!

# ---------------------------------------------------------------------------
# Rust: the whole crate, inline. `#[julia]` marks what Julia may call;
# `#[derive(JuliaStruct)]` asks for a Julia handle (getters, setters, methods,
# finalizer) instead of a raw pointer.
# ---------------------------------------------------------------------------

rust"""
/// Adds two 64-bit integers.
#[julia]
pub fn add(x: i64, y: i64) -> i64 {
    x + y
}

/// Generic core: `x * y` for any `T` that knows how to multiply.
///
/// There is no `mul_api!` macro here, and no `#[no_mangle] extern "C"` wrapper
/// per type: RustCall registers `mul` as generic and monomorphizes it for the
/// type parameters of each Julia call.
#[julia]
pub fn mul<T: std::ops::Mul<Output = T>>(x: T, y: T) -> T {
    x * y
}

/// The arithmetic `Vec2<T>` needs. `std` has no float trait that carries `sqrt`,
/// so the handout spells out the three required operations.
///
/// Only `f64` and `f32` implement it: asking for `Vec2{Float16}` therefore
/// fails instead of silently building a handle Rust cannot allocate.
pub trait Scalar: Copy + std::ops::Add<Output = Self> + std::ops::Mul<Output = Self> {
    fn rustcall_sqrt(self) -> Self;
}

impl Scalar for f64 {
    fn rustcall_sqrt(self) -> Self {
        f64::sqrt(self)
    }
}

impl Scalar for f32 {
    fn rustcall_sqrt(self) -> Self {
        f32::sqrt(self)
    }
}

/// A 2D vector, generic over the scalar type.
///
/// Rust owns the allocation: `Vec2{Float64}` on the Julia side holds a boxed
/// `Vec2<f64>` and a finalizer that frees it with the same library image that
/// allocated it.
#[derive(JuliaStruct)]
pub struct Vec2<T> {
    pub x: T,
    pub y: T,
}

/// `new` becomes the Julia constructor `Vec2{T}(x, y)`; `&self` methods read
/// the handle and `&mut self` methods change it in place. The `x` / `y` field
/// accessors are generated from the struct itself.
#[julia]
impl<T: Scalar> Vec2<T> {
    pub fn new(x: T, y: T) -> Self {
        Vec2 { x, y }
    }

    /// Euclidean norm, in the scalar type of the vector.
    pub fn norm(&self) -> T {
        ((self.x * self.x) + (self.y * self.y)).rustcall_sqrt()
    }

    /// In-place scalar multiplication.
    pub fn scale(&mut self, s: T) {
        self.x = self.x * s;
        self.y = self.y * s;
    }

    /// `self + other`, allocating a new vector.
    ///
    /// The borrowed sibling arrives as the other handle's pointer — the same
    /// shape as `cffi`'s `vec2_*_add`, except that the result is returned by
    /// value instead of written into a caller-provided `out`. RustCall rejects
    /// the call when the two handles are not the same instantiation, when one
    /// has been freed, or when a `&mut` borrow would overlap another borrow.
    pub fn plus(&self, other: &Vec2<T>) -> Vec2<T> {
        Vec2 { x: self.x + other.x, y: self.y + other.y }
    }
}
"""

# ---------------------------------------------------------------------------
# Scalars: one Julia method per scalar type, mirroring the C ABI.
#
# RustCall could infer the type parameters from the arguments and promote
# nothing, but keeping one method per scalar makes the boundary explicit: the
# Rust code above is monomorphic once a Julia method picked `T`.
# ---------------------------------------------------------------------------

"""
    add(x, y) -> Int64

Call the Rust `add` function: `x + y` computed with 64-bit integers. Smaller
integers are widened to `Int64` before the call.
"""
add(x::Integer, y::Integer)::Int64 = @rust add(Int64(x), Int64(y))::Int64

"""
    mul(x, y)

Call the Rust generic `mul`: `x * y`.

RustCall monomorphizes `mul<T>` the first time a scalar type is used and caches
the compiled instantiation, so the three methods below are all the Rust side
needs — there is no `mul_i64` / `mul_f64` / `mul_f32` symbol to declare, and no
macro to write them.

Nothing is promoted, exactly as on the `cffi` side: each method demands the same
type for both arguments, so `mul(1.5f0, 2.0)` is a `MethodError`.
"""
mul(x::Integer, y::Integer)::Int64 = @rust mul(Int64(x), Int64(y))::Int64

mul(x::Float64, y::Float64)::Float64 = @rust mul(x, y)::Float64

mul(x::Float32, y::Float32)::Float32 = @rust mul(x, y)::Float32

# ---------------------------------------------------------------------------
# Generic struct: `#[derive(JuliaStruct)]` binds one Julia type per
# instantiation, so the wrapper below stays generic.
# ---------------------------------------------------------------------------

"""
    Vec2(x, y)
    Vec2{T}(x, y)

Handle to a Rust-allocated `Vec2{T}`. `T` is part of the Julia type, so
`Vec2{Float32}(1, 2)` and `Vec2{Float64}(1, 2)` are distinct types that run
distinct monomorphized Rust code. `Vec2(x, y)` defaults to `T = Float64`.

Fields are read and written through generated accessors (`v.x`, `v.y`); the Rust
allocation is released by a finalizer, so no manual `close` is needed.
"""
Vec2(x::Real, y::Real) = Vec2{Float64}(x, y)

# `Vec2{T}(x, y)`, `v.x`, `v.y` and `scale(v, s)` are generated by RustCall from
# the block above. Everything below is Julia-side sugar over them.

"""
    norm(v::Vec2{T}) -> T

Euclidean norm computed in Rust (`Vec2::norm`) with the scalar type of `v`.
"""
norm

"""
    components(v::Vec2{T}) -> (x, y)

Read both fields through the generated accessors.
"""
components(v::Vec2{T}) where {T} = (v.x, v.y)

function scale!(v::Vec2{T}, s::Real) where {T}
    scale(v, convert(T, s))
    return v
end

Base.:+(a::Vec2{T}, b::Vec2{T}) where {T} = plus(a, b)

function Base.show(io::IO, v::Vec2{T}) where {T}
    x, y = components(v)
    print(io, "Vec2{", T, "}(")
    show(io, x)
    print(io, ", ")
    show(io, y)
    print(io, ")")
    return nothing
end

@doc """
    scale!(v::Vec2{T}, s) -> Vec2{T}

Multiply `v` by `s` in place: Rust mutates the allocation behind the handle.
""" scale!

end # module
