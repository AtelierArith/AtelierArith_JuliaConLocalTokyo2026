//! A tiny C ABI crate used from Julia through `Libdl`.
//!
//! Two shapes of API are demonstrated:
//!
//! * scalars (`add`, `mul`) — `mul` is written once as a generic Rust
//!   function and exposed as one C symbol per scalar type,
//! * a `#[repr(C)]` generic struct (`Vec2<T>`) exposed as concrete,
//!   monomorphized `extern "C"` functions — `vec2_f64_*` and `vec2_f32_*`.
//!
//! C has no generics: `Vec2<f64>` and `Vec2<f32>` are different layouts
//! (16 vs 8 bytes) and therefore need different symbols. The macros below just
//! remove the boilerplate; the ABI is still one function per concrete `T`.

/// Adds two 64-bit integers.
///
/// `#[no_mangle]` + `extern "C"` make it visible to the dynamic linker as the
/// symbol `add`.
#[no_mangle]
pub extern "C" fn add(x: i64, y: i64) -> i64 {
    x + y
}

/// Generic core: `x * y` for any `T` that knows how to multiply.
///
/// The C entry points below are what the FFI exposes; this function itself is
/// plain Rust and works for user types too.
pub fn mul<T>(x: T, y: T) -> T
where
    T: std::ops::Mul<Output = T>,
{
    x * y
}

/// `mul` is generic, `#[no_mangle]` names are not: one wrapper per scalar type.
///
/// Integer multiplication wraps on overflow in release builds (debug builds
/// panic), exactly like Rust's own `*`.
macro_rules! mul_api {
    ($t:ty, $name:ident) => {
        /// Product of two scalars, computed by the generic `mul`.
        #[no_mangle]
        pub extern "C" fn $name(x: $t, y: $t) -> $t {
            mul(x, y)
        }
    };
}

mul_api!(i64, mul_i64);
mul_api!(f64, mul_f64);
mul_api!(f32, mul_f32);

/// A 2D vector with C layout, generic over the scalar type.
///
/// `repr(C)` fixes the layout: `Vec2<f64>` is 16 bytes / align 8 and
/// `Vec2<f32>` is 8 bytes / align 4. Rust owns the allocation; Julia only ever
/// holds the returned `*mut Vec2<T>`.
#[repr(C)]
pub struct Vec2<T> {
    pub x: T,
    pub y: T,
}

/// Generate the C entry points for one concrete scalar type.
///
/// Each invocation produces seven `#[no_mangle]` symbols with the names given
/// by the caller, because a `no_mangle` name cannot be built from a type
/// parameter.
macro_rules! vec2_api {
    ($t:ty, $new:ident, $free:ident, $norm:ident, $scale:ident, $add:ident, $x:ident, $y:ident) => {
        /// Allocate a vector on the Rust heap and leak it to the caller.
        #[no_mangle]
        pub extern "C" fn $new(x: $t, y: $t) -> *mut Vec2<$t> {
            Box::into_raw(Box::new(Vec2 { x, y }))
        }

        /// Free a pointer from the matching constructor.
        ///
        /// # Safety
        /// `p` must be null or a pointer from this crate that is still live.
        #[no_mangle]
        pub unsafe extern "C" fn $free(p: *mut Vec2<$t>) {
            if !p.is_null() {
                drop(Box::from_raw(p));
            }
        }

        /// Euclidean norm.
        ///
        /// # Safety
        /// `p` must be a valid, non-null pointer.
        #[no_mangle]
        pub unsafe extern "C" fn $norm(p: *const Vec2<$t>) -> $t {
            let v = &*p;
            (v.x * v.x + v.y * v.y).sqrt()
        }

        /// In-place scalar multiplication.
        ///
        /// # Safety
        /// `p` must be a valid, non-null pointer.
        #[no_mangle]
        pub unsafe extern "C" fn $scale(p: *mut Vec2<$t>, s: $t) {
            let v = &mut *p;
            v.x *= s;
            v.y *= s;
        }

        /// `out = a + b`, into caller-provided storage.
        ///
        /// # Safety
        /// `a`/`b` must be valid pointers and `out` must be writable.
        #[no_mangle]
        pub unsafe extern "C" fn $add(a: *const Vec2<$t>, b: *const Vec2<$t>, out: *mut Vec2<$t>) {
            let (a, b, out) = (&*a, &*b, &mut *out);
            out.x = a.x + b.x;
            out.y = a.y + b.y;
        }

        /// Read the `x` field, because Julia's `ccall` cannot return a struct
        /// by value.
        ///
        /// # Safety
        /// `p` must be a valid, non-null pointer.
        #[no_mangle]
        pub unsafe extern "C" fn $x(p: *const Vec2<$t>) -> $t {
            (*p).x
        }

        /// Read the `y` field.
        ///
        /// # Safety
        /// `p` must be a valid, non-null pointer.
        #[no_mangle]
        pub unsafe extern "C" fn $y(p: *const Vec2<$t>) -> $t {
            (*p).y
        }
    };
}

vec2_api!(
    f64,
    vec2_f64_new,
    vec2_f64_free,
    vec2_f64_norm,
    vec2_f64_scale,
    vec2_f64_add,
    vec2_f64_x,
    vec2_f64_y
);

vec2_api!(
    f32,
    vec2_f32_new,
    vec2_f32_free,
    vec2_f32_norm,
    vec2_f32_scale,
    vec2_f32_add,
    vec2_f32_x,
    vec2_f32_y
);
