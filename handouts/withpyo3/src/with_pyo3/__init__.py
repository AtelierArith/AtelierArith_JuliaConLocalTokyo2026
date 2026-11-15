"""Python access to the ``vec2_pyo3`` PyO3 extension.

The compiled extension lives in :mod:`with_pyo3.vec2_pyo3`; this package
re-exports its public API so callers can write::

    from with_pyo3 import Vec2, add

    add(2, 3)
    Vec2(3.0, 4.0).norm()
"""

from . import vec2_pyo3 as _native

# Functions registered by the crate's `#[pymodule]` initializer.
add = _native.add
mul_i64 = _native.mul_i64
mul_f64 = _native.mul_f64
mul_f32 = _native.mul_f32

# The `#[pyclass]` registered by the same initializer.
Vec2 = _native.Vec2

# Keep the raw extension module reachable, mirroring the Julia handout's
# `pymodule()` escape hatch.
vec2_pyo3 = _native

__all__ = [
    "Vec2",
    "add",
    "mul_i64",
    "mul_f64",
    "mul_f32",
    "vec2_pyo3",
]
