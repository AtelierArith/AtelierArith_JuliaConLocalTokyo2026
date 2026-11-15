"""
    WithPyO3

The same Rust material as the other handouts, written as a **PyO3 extension**
and used from both Python and Julia. The crate (`deps/vec2_pyo3`) is written for
Python only: `#[pyfunction]`, `#[pyclass]`, `#[pymethods]`, `#[pymodule]`, no
`#[julia]`, no `pub`, and no RustCall dependency.

RustCall's **Python host** binds it without changing it:

```julia
@rust_crate "deps/vec2_pyo3" submodule="Bindings" pyo3_host=true
```

`pyo3_host=true` builds the crate as the extension it already is (pyo3's
`extension-module` build), imports it with PythonCall, and calls the imported
module. Nothing is re-declared in Rust, so the API is exactly what the crate's
`#[pymodule]` initializer registers — and the same object serves Julia and
Python: [`pymodule`](@ref) hands back the imported Python module, so a test can
call `vec2_pyo3.add(2, 3)` in Python syntax after calling `add(2, 3)` in
Julia syntax.

The build and the import are paid on the first call, not on `using`: a Python
interpreter may not be started while a package precompiles, so the generated
module records the crate path and starts it lazily.

Because the crate is a Python extension, its items are concrete — `mul` has
three exported instantiations and `Vec2` is `f64` only, exactly as in
`handouts/rustcrate`. What the Python host adds is reach: a `#[pyclass]`
constructor, Python descriptors for fields, `Python<'_>` arguments and
`PyResult` errors are all ordinary here, because Python is the one making the
calls.
"""
module WithPyO3

using RustCall

# The interpreter, and with it the RustCallPyO3HostExt extension that gives the
# host path its Python.
import PythonCall

# One line: scan the crate, generate the bindings while this package
# precompiles, and (on the first call) build it as a Python extension and import
# it. `submodule=` defines the generated module here as `WithPyO3.Bindings`,
# which is what makes the `using .Bindings` below possible.
@rust_crate joinpath(@__DIR__, "..", "deps", "vec2_pyo3") submodule="Bindings" pyo3_host=true

# `Vec2` and `norm` are the generated bindings themselves: the class is the
# Julia type, and the method is a Julia function taking the object first. The
# rest is called through `Bindings.` so this module's `add`/`mul`/`plus` are its
# own functions rather than new methods of the generated ones.
using .Bindings: Vec2, norm

export add, mul, Vec2, components, norm, scale!, pymodule

# ---------------------------------------------------------------------------
# Scalars
# ---------------------------------------------------------------------------

"""
    add(x, y) -> Int64

Call the extension's `add`: `x + y` computed with 64-bit integers. Smaller
integers are widened to `Int64` before the call.
"""
add(x::Integer, y::Integer)::Int64 = Bindings.add(Int64(x), Int64(y))

"""
    mul(x, y)

Call the extension's `mul`: `x * y`, one registered function per scalar type
(`mul_i64`, `mul_f64`, `mul_f32`). Nothing is promoted, exactly as in the other
handouts: each method demands the same type for both arguments, so
`mul(1.5f0, 2.0)` is a `MethodError`.
"""
mul(x::Integer, y::Integer)::Int64 = Bindings.mul_i64(Int64(x), Int64(y))

mul(x::Float64, y::Float64)::Float64 = Bindings.mul_f64(x, y)

mul(x::Float32, y::Float32)::Float32 = Bindings.mul_f32(x, y)

# ---------------------------------------------------------------------------
# `Vec2`: the `#[pyclass]` itself, with a little Julia-side sugar
# ---------------------------------------------------------------------------

"""
    components(v::Vec2) -> (x, y)

Read both fields through the Python descriptors `#[pyo3(get, set)]` installed
for the class: the host path reads them from the object, not from a Rust field.
"""
components(v::Vec2) = (v.x, v.y)

"""
    scale!(v::Vec2, s) -> Vec2

Multiply `v` by `s` in place: the class's `&mut self` method, called through
Python.
"""
function scale!(v::Vec2, s::Real)
    Bindings.scale(v, Float64(s))
    return v
end

Base.:+(a::Vec2, b::Vec2) = Bindings.plus(a, b)

"""
    pymodule()

The imported Python module itself, as a PythonCall `Py`. This is what makes the
point of the handout checkable: after `add(2, 3)` in Julia, the same extension
answers `pymodule().add(2, 3)` in Python.
"""
pymodule() = Bindings._pyo3_module()

end # module
