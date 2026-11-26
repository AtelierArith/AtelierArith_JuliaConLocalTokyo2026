using Test
import PythonCall
using WithPyO3

@testset "WithPyO3.add" begin
    @test WithPyO3.add(1, 2) == 3
    @test WithPyO3.add(-5, 5) == 0
    @test WithPyO3.add(typemax(Int32) - 1, 1) == typemax(Int32)
    @test WithPyO3.add(Int32(20), Int32(22)) === Int32(42)
end

@testset "WithPyO3.mul (one registered function per type)" begin
    @test WithPyO3.mul(6, 7) === 42
    @test WithPyO3.mul(Int32(6), Int32(7)) === 42   # widened to mul_i64
    @test WithPyO3.mul(1.5, 2.0) === 3.0
    @test WithPyO3.mul(1.5f0, 2.0f0) === 3.0f0      # mul_f32
    @test_throws MethodError WithPyO3.mul(1.5f0, 2.0)
    @test_throws MethodError WithPyO3.mul(1.5, 2)
end

@testset "WithPyO3.Vec2 (a #[pyclass])" begin
    v = Vec2(3.0, 4.0)
    @test v isa Vec2
    @test components(v) == (3.0, 4.0)
    @test norm(v) == 5.0

    @test scale!(v, 2.0) === v
    @test components(v) == (6.0, 8.0)
    @test norm(v) == 10.0

    w = Vec2(1.0, -1.0)
    s = v + w
    @test components(s) == (7.0, 7.0)
    @test components(v) == (6.0, 8.0)   # + does not mutate

    # The `#[pyo3(get, set)]` descriptors are real: assigns go through Python.
    v.x = 1.0
    @test components(v) == (1.0, 8.0)
end

@testset "one extension, two hosts" begin
    py = WithPyO3.pymodule()
    @test py isa PythonCall.Py

    # The same functions, called in Python syntax on the same imported module.
    @test PythonCall.pyconvert(Int, py.add(2, 3)) == 5
    @test PythonCall.pyconvert(Float64, py.mul_f64(1.5, 2.0)) == 3.0

    # The same class, constructed in Python: `Vec2(...)` there, `Vec2(...)` here.
    pv = py.Vec2(3.0, 4.0)
    @test PythonCall.pyconvert(Float64, pv.norm()) == 5.0
    @test PythonCall.pyconvert(Float64, pv.x) == 3.0
    @test PythonCall.pyconvert(Int, py.add(py.mul_i64(6, 7), 0)) == 42
end

@testset "the crate is built lazily and reused" begin
    # `using WithPyO3` did not start Python; the first call above did, and the
    # module the host path built is the one `pymodule()` returns.
    @test WithPyO3.Bindings._PYO3_MODULE[] !== nothing
    @test parentmodule(WithPyO3.Bindings) === WithPyO3
end
