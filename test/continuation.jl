@testset "rebuilding models and continuation in geometry" begin
    H = [sx*sy*sz, sz*tx*tz]
    for normalize in (false, true), orthogonalize in (false, true)
        model = ODEModel(1.0, 2.0, 1, 1, 3, H; normalize, orthogonalize)
        @test remake_model(model).B == model.B
    end
    model = ODEModel(1.0, 2.0, basisIndices(1, 1, 3, H)[1:2:end, :], H; normalize=true)
    @test remake_model(model; γ=2.1).ijkl == model.ijkl            # not a rectangular J, K, L set

    # Nagata equilibrium at Re = 200, from γ = 2 to 2.1 and back
    model = ODEModel(1.0, 2.0, 1, 1, 3, H; normalize=true)
    xguess = [0.117, -0.0402, 0.201, -0.00779, -0.0158, 0.00719, -0.00551, 0.0126, -0.0281,
              -0.00619, -0.0102, -0.0121, -0.0144, -0.0222, -0.00386, 0.01876, 0.0229]
    points = continue_γ(model, xguess, 200.0, [2.0, 2.05, 2.1, 2.05, 2.0])
    @test all(p.converged && p.residual < 1e-8 for p in points)
    @test [p.γ for p in points] == [2.0, 2.05, 2.1, 2.05, 2.0]
    @test points[1].x ≈ points[end].x
    @test points[1].shear ≈ 2.1927 atol=1e-4
    @test points[3].shear != points[1].shear
    @test !isnan(points[1].dissipation)
    @test isnan(only(continue_α(model, points[1].x, 200.0, [1.0]; compute_dissipation=false)).dissipation)

    # TWModel is an ODEModel with traveling-wave fields
    @test is_tw(TWModel(1.0, 2.0, 1, 1, 2, [sz*tx]; normalize=true))
    @test !is_tw(model)
end
