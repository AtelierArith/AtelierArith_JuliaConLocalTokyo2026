using Test
using Cffi

@testset "Cffi.add" begin
    @test Cffi.add(1, 2) == 3
    @test Cffi.add(-5, 5) == 0
    @test Cffi.add(typemax(Int64) - 1, 1) == typemax(Int64)
    @test Cffi.add(Int32(20), Int32(22)) == 42
end

@testset "Cffi.mul" begin
    @test Cffi.mul(6, 7) === 42
    @test Cffi.mul(Int32(6), Int32(7)) === 42   # widened to the i64 symbol
    @test Cffi.mul(1.5, 2.0) === 3.0
    @test Cffi.mul(1.5f0, 2.0f0) === 3.0f0      # f32 symbol, f32 result
    @test Cffi.mul(-2.0f0, 2.5f0) === -5.0f0

    # The C ABI is monomorphic: unlike Julia's `*`, nothing is promoted.
    @test_throws MethodError Cffi.mul(1.5f0, 2.0)
    @test_throws MethodError Cffi.mul(1.5, 2)
end

@testset "Cffi.Vec2 (Rust-owned handle)" begin
    v = Vec2(3.0, 4.0)
    @test v isa Vec2{Float64}
    @test components(v) == (3.0, 4.0)
    @test norm(v) === 5.0

    @test scale!(v, 2.0) === v
    @test components(v) == (6.0, 8.0)
    @test norm(v) === 10.0

    w = Vec2(1, -1)
    s = v + w
    @test components(s) == (7.0, 7.0)
    @test components(v) == (6.0, 8.0)  # + does not mutate
    @test occursin("Vec2{Float64}(7.0, 7.0)", sprint(show, s))

    f = Vec2{Float32}(3, 4)
    @test f isa Vec2{Float32}
    @test components(f) === (3.0f0, 4.0f0)
    @test norm(f) === 5.0f0
    @test scale!(f, 0.5) === f
    @test norm(f) === 2.5f0

    g = Vec2{Float32}(3, 4)
    @test norm(g + g) === 10.0f0

    @test_throws MethodError v + f                  # no silent type mixing
    @test_throws ArgumentError Vec2{Float16}(1, 2)  # not exported by Rust
end
