//! The Rust half of `handouts/rustcrate`.
//!
//! `@rust_crate` binds **concrete** items only: a `#[julia]` item that is
//! generic over a type parameter is refused, because every bound item needs an
//! `extern "C"` entry point with concrete arguments. Everything here is
//! therefore concrete — `Vec2d` (`Vec2<f64>`) and `Vec2f` (`Vec2<f32>`) are two
//! structs, and `handouts/rustcrate/src` layers a Julia `Vec2{T}` over the two
//! handles.
//!
//! The one generic item, `mul<T>`, is not here: it lives in a `rust"""` block
//! in `src/RustCrateExample.jl`, where RustCall monomorphizes it on demand.
//! One package can carry both front doors — the crate for the items that are
//! concrete, a block for the item that is not.

use rustcall_julia_macros::julia;

// ---------------------------------------------------------------------------
// Scalars
// ---------------------------------------------------------------------------

/// Adds two 64-bit integers.
#[julia]
pub fn add(x: i64, y: i64) -> i64 {
    x + y
}

// `mul<T>` is not here: `#[julia]` cannot name a type parameter, so the generic
// function lives in the `rust"""` block in `src/RustCrateExample.jl`.

/// Generic core of `sub`: `x - y`. Plain Rust, and not exported directly — the
/// C boundary needs concretely typed entry points, so the monomorphizations
/// below are written by hand.
fn sub<T>(x: T, y: T) -> T
where
    T: std::ops::Sub<Output = T>,
{
    x - y
}

/// `sub<T>` as `@rust_crate` can bind it: one `#[julia]` function per scalar
/// type. Adding a type is a Rust function **and** a Julia method — the cost the
/// `rust"""` block above avoids for `mul`.
#[julia]
pub fn sub_i64(x: i64, y: i64) -> i64 {
    sub(x, y)
}

#[julia]
pub fn sub_f64(x: f64, y: f64) -> f64 {
    sub(x, y)
}

#[julia]
pub fn sub_f32(x: f32, y: f32) -> f32 {
    sub(x, y)
}

// ---------------------------------------------------------------------------
// `Vec2<f64>`: concrete, because a `#[julia]` struct cannot be generic here
// ---------------------------------------------------------------------------

/// `Vec2<f64>`. Rust owns the allocation; Julia holds the generated handle.
#[julia]
pub struct Vec2d {
    pub x: f64,
    pub y: f64,
}

/// Every method is marked `#[julia]` as well as the block: that is what the
/// crate flavour exposes, and it is why `Vec2d` and `Vec2f` below can share
/// method names (`norm`, `scale`, `plus`) without colliding — they are methods
/// of different Julia functions' first argument.
#[julia]
impl Vec2d {
    #[julia]
    pub fn new(x: f64, y: f64) -> Self {
        Vec2d { x, y }
    }

    #[julia]
    pub fn norm(&self) -> f64 {
        (self.x * self.x + self.y * self.y).sqrt()
    }

    #[julia]
    pub fn scale(&mut self, s: f64) {
        self.x *= s;
        self.y *= s;
    }

    /// A borrowed sibling: the crate flavour passes the other handle's pointer
    /// and checks it, and returns a new boxed `Vec2d`.
    #[julia]
    pub fn plus(&self, other: &Vec2d) -> Vec2d {
        Vec2d {
            x: self.x + other.x,
            y: self.y + other.y,
        }
    }
}

// ---------------------------------------------------------------------------
// `Vec2<f32>`
// ---------------------------------------------------------------------------

/// `Vec2<f32>`.
#[julia]
pub struct Vec2f {
    pub x: f32,
    pub y: f32,
}

#[julia]
impl Vec2f {
    #[julia]
    pub fn new(x: f32, y: f32) -> Self {
        Vec2f { x, y }
    }

    #[julia]
    pub fn norm(&self) -> f32 {
        (self.x * self.x + self.y * self.y).sqrt()
    }

    #[julia]
    pub fn scale(&mut self, s: f32) {
        self.x *= s;
        self.y *= s;
    }

    #[julia]
    pub fn plus(&self, other: &Vec2f) -> Vec2f {
        Vec2f {
            x: self.x + other.x,
            y: self.y + other.y,
        }
    }
}

// ---------------------------------------------------------------------------
// Rust-side tests: the crate is ordinary Rust, so `cargo test` runs these
// beside the Julia suite, exactly as `handouts/cffi/test/rust_api.rs` runs
// beside `handouts/cffi/test/runtests.jl`.
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_two_numbers() {
        assert_eq!(add(1, 2), 3);
        assert_eq!(add(-5, 5), 0);
    }

    #[test]
    fn sub_works_for_each_scalar() {
        assert_eq!(sub_i64(6, 7), -1);
        assert_eq!(sub_f64(1.5, 2.0), -0.5);
        assert_eq!(sub_f32(1.5, 2.0), -0.5f32);
    }

    #[test]
    fn plus_does_not_mutate_the_receiver() {
        let a = Vec2d::new(1.0, 2.0);
        let b = Vec2d::new(10.0, 20.0);
        let c = a.plus(&b);
        assert_eq!((c.x, c.y), (11.0, 22.0));
        assert_eq!((a.x, a.y), (1.0, 2.0));
    }

    #[test]
    fn f32_roundtrip() {
        let mut v = Vec2f::new(3.0, 4.0);
        assert_eq!(v.norm(), 5.0);
        v.scale(2.0);
        assert_eq!(v.norm(), 10.0);
    }
}
