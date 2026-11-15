"""Tests for the Python side of the `vec2_pyo3` extension."""

import math

import pytest

from with_pyo3 import Vec2, add, mul_f32, mul_f64, mul_i64, vec2_pyo3


def test_extension_module_is_importable() -> None:
    assert vec2_pyo3.__name__ == "with_pyo3.vec2_pyo3"


def test_add() -> None:
    assert add(2, 3) == 5
    assert add(-10, 4) == -6


@pytest.mark.parametrize(
    ("func", "x", "y", "expected"),
    [
        (mul_i64, 6, 7, 42),
        (mul_f64, 1.5, 2.0, 3.0),
        (mul_f32, 1.5, 2.0, 3.0),
    ],
)
def test_mul(func, x, y, expected) -> None:
    assert func(x, y) == pytest.approx(expected)


def test_vec2_properties() -> None:
    v = Vec2(3.0, 4.0)
    assert (v.x, v.y) == (3.0, 4.0)


def test_vec2_properties_are_settable() -> None:
    v = Vec2(1.0, 2.0)
    v.x = 5.0
    v.y = 12.0
    assert (v.x, v.y) == (5.0, 12.0)


def test_vec2_norm() -> None:
    assert Vec2(3.0, 4.0).norm() == pytest.approx(5.0)


def test_vec2_scale_mutates_in_place() -> None:
    v = Vec2(3.0, 4.0)
    result = v.scale(2.0)
    assert result is None
    assert (v.x, v.y) == pytest.approx((6.0, 8.0))


def test_vec2_plus_returns_a_new_vector() -> None:
    a = Vec2(1.0, 2.0)
    b = Vec2(3.0, 4.0)
    c = a.plus(b)
    assert (c.x, c.y) == pytest.approx((4.0, 6.0))
    assert (a.x, a.y) == (1.0, 2.0)
    assert (b.x, b.y) == (3.0, 4.0)
    assert math.isclose(c.norm(), math.hypot(4.0, 6.0))
