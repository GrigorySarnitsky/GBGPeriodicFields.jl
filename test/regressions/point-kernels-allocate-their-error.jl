# DEFECT: the point kernels converted a coordinate to its grid cell with `floor(Int, x)`, whose
# `InexactError` carries the offending value, so on a device the kernel contained an allocation. Under
# AMDGPU 2.8 such a kernel starts a host task that polls for the allocation: in a session with one
# default thread every later wait on the device took about 20 ms (a 4.4 ms gather at 128³ with 10⁶
# points), and a NaN coordinate hung the call instead of raising.
#
# FOUND: 2026-12-28, by the consumer's tracer run on ROCm. FIXED: the commit that added this file.
#
# The slowdown and the hang need an AMD device (`test/gpu/suite.jl` raises there). What a host can check
# is the cause: the error raised stores nothing, and every coordinate without a cell still raises it.
using Test
using GBGPeriodicFields

@testset "a point with no grid cell raises an error that stores nothing" begin
  # A threaded launch wraps the error in the task's own; the cause is what is asserted.
  root(e) = e isa TaskFailedException ? root(e.task.exception) :
            e isa CompositeException ? root(first(e.exceptions)) : e
  raised(call) = try call(); nothing catch e; root(e) end

  Unlocatable = GBGPeriodicFields.Interpolation.UnlocatablePointError
  locate = GBGPeriodicFields.Interpolation._locate
  @test Base.issingletontype(Unlocatable)

  for T in (Float64, Float32)
    # Hand-computed cells, on both sides of the origin and on a node.
    @test locate(T(2.75), T(0), T(0.5), 8) === (5, T(0.5))
    @test locate(T(-0.25), T(0), T(0.5), 8) === (-1, T(0.5))
    @test locate(T(1), T(0), T(0.5), 8) === (2, T(0))

    grid = Grid3D((8, 8, 8), (T(2π), T(2π), T(2π)))
    field = ScalarFieldPhysical(Array, (x, y, z) -> sin(x), grid)
    spectral = to_spectral(field, FieldTransformPlans(Array, grid))
    ones_at_points = ScalarPointValues(ones(T, 5))
    for hostile in (T(NaN), T(Inf), -T(Inf), T(1e30)), axis in 1:3
      positions = ones(T, 5, 3)
      positions[4, axis] = hostile
      points = PointSet(positions)
      @test raised(() -> interpolate(field, points, CatmullRom)) isa Unlocatable
      @test raised(() -> anterpolate(grid, points, ones_at_points, CatmullRom)) isa Unlocatable
      @test raised(() -> interpolate(spectral, points, NUFFT(spectral))) isa Unlocatable
    end
  end
end
