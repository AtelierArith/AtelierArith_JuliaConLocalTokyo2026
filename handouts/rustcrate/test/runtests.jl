using Test
using RustCall: RustCall
using RustCrateExample

@testset "RustCrateExample.add" begin
    @test RustCrateExample.add(1, 2) == 3
    @test RustCrateExample.add(-5, 5) == 0
    @test RustCrateExample.add(typemax(Int32) - 1, 1) == typemax(Int32)
    @test RustCrateExample.add(Int32(20), Int32(22)) == 42
    @test RustCrateExample.add(Int32(20), Int32(22)) === Int32(42)
end

@testset "RustCrateExample.mul (one exported function per type)" begin
    @test RustCrateExample.mul(6, 7) === 42
    @test RustCrateExample.mul(Int32(6), Int32(7)) === 42   # widened to mul_i64
    @test RustCrateExample.mul(1.5, 2.0) === 3.0
    @test RustCrateExample.mul(1.5f0, 2.0f0) === 3.0f0      # mul_f32
    @test RustCrateExample.mul(-2.0f0, 2.5f0) === -5.0f0

    # The C ABI is monomorphic: unlike Julia's `*`, nothing is promoted.
    @test_throws MethodError RustCrateExample.mul(1.5f0, 2.0)
    @test_throws MethodError RustCrateExample.mul(1.5, 2)
end

@testset "RustCrateExample.sub (one exported function per type)" begin
    @test RustCrateExample.sub(6, 7) === -1
    @test RustCrateExample.sub(Int32(6), Int32(7)) === -1   # widened to sub_i64
    @test RustCrateExample.sub(1.5, 2.0) === -0.5
    @test RustCrateExample.sub(1.5f0, 2.0f0) === -0.5f0      # sub_f32
    @test RustCrateExample.sub(-2.0f0, 2.5f0) === -4.5f0

    @test_throws MethodError RustCrateExample.sub(1.5f0, 2.0)
    @test_throws MethodError RustCrateExample.sub(1.5, 2)
end

@testset "a new scalar type: mul on demand, sub by hand" begin
    # `mul` is generic Rust in the block: one Julia method was the whole change,
    # and the first call specializes `mul<i16>` — the result keeps `Int16`.
    @test RustCrateExample.mul(Int16(6), Int16(7)) === Int16(42)

    # `sub` is bound from the crate, which lists its instantiations: there is no
    # `sub_i16` wrapper, so the integer method widens to `i64` instead.
    @test RustCrateExample.sub(Int16(6), Int16(7)) === -1
end

@testset "RustCrateExample.Vec2 (crate handle)" begin
    v = Vec2(3.0, 4.0)
    @test v isa Vec2{Float64}
    @test v.handle isa RustCrateExample.Bindings.Vec2d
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
    @test f.handle isa RustCrateExample.Bindings.Vec2f
    @test components(f) === (3.0f0, 4.0f0)
    @test norm(f) === 5.0f0
    @test scale!(f, 0.5) === f
    @test norm(f) === 2.5f0

    g = Vec2{Float32}(3, 4)
    @test norm(g + g) === 10.0f0

    @test_throws MethodError v + f                  # no silent type mixing

    # Fields are read through the generated accessors on the handle.
    @test v.handle.x == 6.0
    v.handle.x = 1.0
    @test components(v) == (1.0, 8.0)

    @test typeof(Vec2(1.0, 2.0)) !== typeof(Vec2{Float32}(1, 2))
end

@testset "RustCrateExample unsupported scalar" begin
    # `@rust_crate` binds the two concrete structs the crate declares, so the
    # table `handouts/rustcall` pushes into Rust lives in Julia here.
    err = try
        Vec2{Float16}(1, 2)
        nothing
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("Vec2{Float16}", sprint(showerror, err))
    @test occursin("Float64", sprint(showerror, err))
end

@testset "RustCrateExample ownership" begin
    # The handle inside the Julia wrapper is a RustCall object: finalizing it
    # releases the Rust allocation, and using it afterwards is an error rather
    # than a use-after-free.
    v = Vec2(3.0, 4.0)
    finalize(v.handle)
    @test_throws RustCall.RustError norm(v)

    # Dropped by the GC: each finalizer frees through the image that allocated.
    for _ in 1:100
        Vec2(1.0, 2.0)
    end
    GC.gc()
    @test norm(Vec2(3.0, 4.0)) === 5.0
end
