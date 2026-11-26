using Test
using RustCall: RustCall
using RustCallExample

@testset "RustCallExample.add" begin
    @test RustCallExample.add(1, 2) == 3
    @test RustCallExample.add(-5, 5) == 0
    @test RustCallExample.add(typemax(Int32) - 1, 1) == typemax(Int32)
    @test RustCallExample.add(Int32(20), Int32(22)) == 42
    @test RustCallExample.add(Int32(20), Int32(22)) === Int32(42)
end

@testset "RustCallExample.mul (on-demand monomorphization)" begin
    @test RustCallExample.mul(6, 7) === 42
    @test RustCallExample.mul(Int32(6), Int32(7)) === 42   # widened to the i64 call
    @test RustCallExample.mul(1.5, 2.0) === 3.0
    @test RustCallExample.mul(1.5f0, 2.0f0) === 3.0f0      # f32 instantiation, f32 result
    @test RustCallExample.mul(-2.0f0, 2.5f0) === -5.0f0

    # The C ABI is monomorphic: unlike Julia's `*`, nothing is promoted.
    @test_throws MethodError RustCallExample.mul(1.5f0, 2.0)
    @test_throws MethodError RustCallExample.mul(1.5, 2)
end

@testset "RustCallExample.Vec2 (Rust-owned handle)" begin
    v = Vec2(3.0, 4.0)
    @test v isa Vec2{Float64}
    @test components(v) == (3.0, 4.0)
    @test components(v) === (3.0, 4.0)
    @test norm(v) === 5.0

    @test scale!(v, 2.0) === v
    @test components(v) == (6.0, 8.0)
    @test norm(v) === 10.0

    w = Vec2(1, -1)                 # `Vec2(x, y)` defaults to Float64
    @test w isa Vec2{Float64}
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
    @test_throws ArgumentError RustCallExample.plus(v, f)  # the borrowed handle must
                                                    # be the same instantiation

    # Fields are read *and written* through generated accessors.
    v.x = 1.0
    @test components(v) == (1.0, 8.0)

    # `T` really is part of the handle type: the two instantiations are
    # different Julia types, not two spellings of one.
    @test typeof(Vec2(1.0, 2.0)) !== typeof(Vec2{Float32}(1, 2))
end

@testset "RustCallExample.Vec2 unsupported scalar" begin
    # `Vec2<T>` only exists for the `T` that implement the Rust `Scalar` trait
    # above. `cffi` rejects `Float16` in its Julia-side table, before any Rust
    # code runs; RustCall defers to the compiler and monomorphizer instead.
    @test_throws ErrorException Vec2{Float16}(1, 2)
end

@testset "RustCallExample.Vec2 ownership" begin
    # A finalized handle cannot be used: RustCall records the destructor and the
    # liveness flag of the image that allocated it. `cffi`'s raw `Ptr{Cvoid}`
    # has no such check — this would be a use-after-free.
    v = Vec2(3.0, 4.0)
    finalize(v)
    @test_throws RustCall.RustError norm(v)

    # Many handles, dropped by the GC: each finalizer must free through the
    # image that allocated it.
    for _ in 1:100
        Vec2(1.0, 2.0)
    end
    GC.gc()
    @test norm(Vec2(3.0, 4.0)) === 5.0
end
