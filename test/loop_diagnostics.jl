@testset "reference-space loop diagnostics" begin
    B = [2.0 0.8 0.2; 0.8 1.5 0.1; 0.2 0.1 1.0]
    V = [1.0 0.0; 0.0 1.0; 0.0 0.0]
    p = MetricProjection(B, V)
    P = project_state(p, Matrix{Float64}(I, 3, 3))
    @test P * P ≈ P
    @test P' * B ≈ B * P
    @test project_coefficients(p, V) ≈ Matrix{Float64}(I, 2, 2)
    @test project_state(p, [0.0, 0.0, 1.0]) != zeros(3)
    @test norm(V' * B * ([0.0, 0.0, 1.0] - P[:, 3])) < 1e-15
    @test project_state(MetricProjection(B, Matrix{Float64}(I, 3, 3)), B) ≈ B
    @test_throws ArgumentError MetricProjection([1.0 1.0; 0.0 1.0], ones(2, 1))
    @test_throws PosDefException MetricProjection([1.0 0.0; 0.0 -1.0], ones(2, 1))
    @test_throws PosDefException MetricProjection(Matrix{Float64}(I, 3, 3), ones(3, 2))
    @test_throws DimensionMismatch MetricProjection(B, ones(2, 1))

    for n in (31, 32)
        T = 7.0
        t = (0:n-1) .* (T / n)
        X = permutedims(hcat(2 .+ cos.(2π .* t ./ T), sin.(4π .* t ./ T), zeros(n)))
        exact = permutedims(hcat(-(2π/T) .* sin.(2π .* t ./ T),
                                (4π/T) .* cos.(4π .* t ./ T), zeros(n)))
        dX = periodic_time_derivative(X, T)
        @test dX ≈ exact atol=3e-14
        @test periodic_time_derivative(X, 2T) ≈ dX / 2
        @test periodic_time_derivative(ones(3, n), T) == zeros(3, n)
        # A manufactured reference system with forcing orthogonal to span(V).
        unresolved = [0.0, 0.0, 1.0] - P[:, 3]
        F = exact .+ unresolved
        original = copy(X)
        result = loop_defect_diagnostics(p, X, dX, F; state_scale=2.0, rate_scale=3.0)
        s = result.summary
        @test X == original
        @test s.reconstruction_rms == 0
        @test s.defect_rms ≈ physical_norm(B, unresolved)
        @test s.retained_defect_max < 1e-13
        @test s.complementary_defect_rms ≈ s.unresolved_forcing_rms
        @test s.weak_dual_rms ≈ s.defect_rms
        @test s.defect_relative_rms ≈ s.defect_rms / 3
        @test s.defect_rms^2 ≈ s.retained_defect_rms^2 + s.complementary_defect_rms^2
        @test maximum(abs.(result.series.weak_dual - result.series.defect)) < 1e-14
        # Changing the trial period cannot shrink the fixed normalization scale.
        slowed = loop_defect_diagnostics(p, X, dX/2, exact; state_scale=2.0, rate_scale=3.0)
        @test slowed.summary.defect_rms > 0.1
        perfect = loop_defect_diagnostics(p, X, dX, exact; state_scale=2.0, rate_scale=3.0)
        @test perfect.summary.defect_max < 1e-13
        weights = collect(1.0:n)
        weighted = loop_defect_diagnostics(p, X, dX, F; reference=X .+ [1, 0, 0],
                                          state_scale=2.0, rate_scale=3.0, weights)
        @test weighted.summary.reconstruction_rms ≈ sqrt(2)
        @test weighted.summary.reconstruction_relative_rms ≈ sqrt(2)/2
        @test weighted.summary.defect_rms ≈ sqrt(dot(weights, weighted.series.defect.^2)/sum(weights))
        @test_throws ArgumentError loop_defect_diagnostics(p, X, dX, F; state_scale=0.0, rate_scale=1.0)
        @test_throws ArgumentError loop_defect_diagnostics(p, X, dX, F; state_scale=1.0, rate_scale=1.0, weights=zeros(n))
        @test_throws DimensionMismatch loop_defect_diagnostics(p, X, dX[:, 1:end-1], F; state_scale=1.0, rate_scale=1.0)
    end
    @test_throws ArgumentError periodic_time_derivative(ones(2, 8), 0.0)
    @test_throws ArgumentError periodic_time_derivative(ones(2, 2), 1.0)

    H = [sx * sy * sz, sz * tx * tz]
    source = ODEModel(1.0, 2.0, 1, 1, 3, H; normalize=false)
    target = ODEModel(1.0, 2.0, 1, 1, 4, H; normalize=true)
    E = nested_embedding(source, target)
    @test E' * target.B * E ≈ source.B
    x = collect(range(-0.1, 0.1; length=length(source)))
    a, b = VelocityField(source, x), VelocityField(target, E*x)
    for component in (:u, :v, :w)
        @test a(component, 0.3, -0.24, 0.7) ≈ b(component, 0.3, -0.24, 0.7) atol=1e-15
    end
    @test project_coefficients(MetricProjection(target.B, E), E*x) ≈ x
    @test_throws ErrorException nested_embedding(target, source)
    changed = ODEModel(1.1, 2.0, 1, 1, 3, H; normalize=false)
    @test_throws ArgumentError nested_embedding(source, changed)
end
