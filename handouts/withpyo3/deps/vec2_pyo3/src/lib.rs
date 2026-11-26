//! The Rust half of `handouts/withpyo3`.
//!
//! A PyO3 extension and nothing else — the same material as the other
//! handouts, written the way a Python extension is written. RustCall does not
//! change this file: `pyo3_host=true` builds it as the extension it already is,
//! imports it through PythonCall, and calls the imported module, so the same
//! functions and the same class are reached from Julia **and** from Python.
//!
//! Note what is *not* here compared with `handouts/rustcrate`: no
//! `rustcall_julia_macros`, no `#[julia]`, no `pub`. PyO3's `#[pymodule]`
//! initializer at the bottom registers everything; whatever it does not
//! register does not exist for either host.

use pyo3::prelude::*;

// ---------------------------------------------------------------------------
// Scalars
// ---------------------------------------------------------------------------

/// Adds two 32-bit integers.
#[pyfunction]
fn add(x: i32, y: i32) -> i32 {
    x + y
}

/// Generic core: `x * y` for any `T` that knows how to multiply. Like
/// `@rust_crate`, the Python boundary needs concretely typed functions, so only
/// its monomorphizations are registered.
fn mul<T>(x: T, y: T) -> T
where
    T: std::ops::Mul<Output = T>,
{
    x * y
}

#[pyfunction]
fn mul_i64(x: i64, y: i64) -> i64 {
    mul(x, y)
}

#[pyfunction]
fn mul_f64(x: f64, y: f64) -> f64 {
    mul(x, y)
}

#[pyfunction]
fn mul_f32(x: f32, y: f32) -> f32 {
    mul(x, y)
}

// ---------------------------------------------------------------------------
// A `#[pyclass]`: the Python class is also the Julia type
// ---------------------------------------------------------------------------

/// A 2D vector. `#[pyo3(get, set)]` installs Python's descriptors for `x` and
/// `y`; RustCall's host path reads fields through those, so `v.x` works in
/// Julia exactly as `v.x` does in Python.
#[pyclass]
struct Vec2 {
    #[pyo3(get, set)]
    x: f64,
    #[pyo3(get, set)]
    y: f64,
}

/// `#[pymethods]` is the method table of the Python class, and RustCall binds
/// each method as a Julia function taking the object first: `norm(v)`.
#[pymethods]
impl Vec2 {
    /// `#[new]` is the constructor Python calls as `Vec2(3.0, 4.0)`, and Julia
    /// as its own `Vec2(3.0, 4.0)`.
    #[new]
    fn new(x: f64, y: f64) -> Self {
        Vec2 { x, y }
    }

    fn norm(&self) -> f64 {
        (self.x * self.x + self.y * self.y).sqrt()
    }

    fn scale(&mut self, s: f64) {
        self.x *= s;
        self.y *= s;
    }

    /// A borrowed sibling, in the Python spelling: PyO3 passes a Python object
    /// and the class borrows it for the call.
    fn plus(&self, other: &Vec2) -> Vec2 {
        Vec2 {
            x: self.x + other.x,
            y: self.y + other.y,
        }
    }
}

/// The module initializer Python's importer calls. The host path imports this
/// module and calls it through Python, so this list is the whole API.
#[pymodule]
fn vec2_pyo3(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_function(wrap_pyfunction!(add, m)?)?;
    m.add_function(wrap_pyfunction!(mul_i64, m)?)?;
    m.add_function(wrap_pyfunction!(mul_f64, m)?)?;
    m.add_function(wrap_pyfunction!(mul_f32, m)?)?;
    m.add_class::<Vec2>()?;
    Ok(())
}
