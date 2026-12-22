@testset "shear, dissipation and orthogonal basis functions" begin
    H = [sx*sy*sz, sz*tx*tz]
    for orthogonalize in (false, true)
        model = ODEModel(1.0, 2.0, 1, 2, 3, H; orthogonalize)
        x = collect(range(-0.2, 0.3; length=length(model)))
        @test shear_function(model.Ψ)(x) == shear(x, model) == power_input(model, x)
        D = build_dissipation_matrix(model)
        @test dissipation_function(model.Ψ)(x) == dissipation_rate(D, x)
        @test D ≈ -model.A2        # <curl Ψi, curl Ψj> = -<Ψi, ∇²Ψj> for divergence-free, no-slip fields
    end

    # Sum of two basis functions with the same Fourier modes
    ijkl = [6 1 1 1; 6 1 1 3]
    f, g = basisSet(1.0, 2.0, ijkl; orthogonalize=true)
    @test (f + g)(0.3, 0.2, 0.7) ≈ f(0.3, 0.2, 0.7) + g(0.3, 0.2, 0.7)
end
