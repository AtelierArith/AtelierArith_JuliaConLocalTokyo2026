//! Rust-side tests for the `cffi_add` crate.
//!
//! Living in `test/` next to Julia's `test/runtests.jl`; Cargo finds it through
//! the explicit `[[test]]` entry in `Cargo.toml` (Cargo's default location is
//! `tests/`). Because this is an integration test, it only sees the public API,
//! exactly like a C caller would.

use cffi_add::*;

#[test]
fn adds_two_numbers() {
    assert_eq!(add(1, 2), 3);
    assert_eq!(add(-5, 5), 0);
}

#[test]
fn mul_works_for_scalars() {
    assert_eq!(mul(6i64, 7), 42);
    assert_eq!(mul(1.5f64, 2.0), 3.0);
    assert_eq!(mul(1.5f32, 2.0), 3.0f32);
}

#[test]
fn mul_is_generic_over_user_types() {
    #[derive(Debug, PartialEq, Clone, Copy)]
    struct Meters(f64);

    impl std::ops::Mul for Meters {
        type Output = Meters;
        fn mul(self, other: Meters) -> Meters {
            Meters(self.0 * other.0)
        }
    }

    assert_eq!(mul(Meters(2.0), Meters(3.0)), Meters(6.0));
}

#[test]
fn generic_layout_is_concrete() {
    assert_eq!(std::mem::size_of::<Vec2<f64>>(), 16);
    assert_eq!(std::mem::size_of::<Vec2<f32>>(), 8);
    assert_eq!(std::mem::align_of::<Vec2<f64>>(), 8);
    assert_eq!(std::mem::align_of::<Vec2<f32>>(), 4);
}

#[test]
fn f64_roundtrip() {
    unsafe {
        let p = vec2_f64_new(3.0, 4.0);
        assert_eq!(vec2_f64_x(p), 3.0);
        assert_eq!(vec2_f64_y(p), 4.0);
        assert_eq!(vec2_f64_norm(p), 5.0);
        vec2_f64_scale(p, 2.0);
        assert_eq!(vec2_f64_norm(p), 10.0);
        vec2_f64_free(p);
    }
}

#[test]
fn f32_roundtrip() {
    unsafe {
        let p = vec2_f32_new(3.0, 4.0);
        assert_eq!(vec2_f32_x(p), 3.0f32);
        assert_eq!(vec2_f32_norm(p), 5.0f32);
        vec2_f32_free(p);
    }
}

#[test]
fn add_writes_into_out_param() {
    unsafe {
        let a = vec2_f64_new(1.0, 2.0);
        let b = vec2_f64_new(10.0, 20.0);
        let mut out = Vec2 { x: 0.0, y: 0.0 };
        vec2_f64_add(a, b, &mut out);
        assert_eq!((out.x, out.y), (11.0, 22.0));
        vec2_f64_free(a);
        vec2_f64_free(b);
    }
}

#[test]
fn free_null_is_noop() {
    unsafe {
        vec2_f64_free(std::ptr::null_mut());
        vec2_f32_free(std::ptr::null_mut());
    }
}
