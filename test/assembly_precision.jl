# The products of high-degree polynomials in y have large coefficients of alternating sign. Assembled in Float64, the
# operators lose accuracy fast with L: x'N(x), which is zero in exact arithmetic, reached 5e-2 |x||N(x)| at L=17.
@testset "assembly precision at high L" begin
    for L in (9, 17), normalize in (false, true)
        model = ODEModel(1.14, 2.5, 1, 1, L, [sz * tx * tz]; normalize)
        x = randn(MersenneTwister(1), length(model))
        Nx = model.N(x)
        @test eltype(model.B) == eltype(model.N.val) == Float64
        @test abs(dot(x, Nx)) < 1e-12 * norm(x) * norm(Nx)
        @test model.B ≈ model.B' rtol = 1e-15
    end
    exact = setprecision(() -> ODEModel(big(1.14), big(2.5), 1, 1, 13, [sz * tx * tz]; normalize = true), BigFloat, 256)
    model = ODEModel(1.14, 2.5, 1, 1, 13, [sz * tx * tz]; normalize = true)
    x = randn(MersenneTwister(1), length(model))
    @test model.N(x) ≈ exact.N(big.(x)) rtol = 1e-12
    @test model.A1 ≈ exact.A1 rtol = 1e-13
    @test model.A2 ≈ exact.A2 rtol = 1e-13
end
