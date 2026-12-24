using CloudAtlas: rhs!

@testset "in-place ordered kernels" begin
    H = [sx * sy * sz, sz * tx * tz]
    for (rung, group, normalize) in (((1,1,3), H, false), ((1,2,3), H, true),
                                     ((1,1,1), Symmetry[], false), ((0,1,2), [sz], true))
        model = ODEModel(1.0, 2.0, rung..., group; normalize)
        m = length(model)
        rng = MersenneTwister(921 + m)
        x, v = randn(rng, m), randn(rng, m)
        x ./= sqrt(x' * model.B * x)
        v ./= sqrt(v' * model.B * v)
        xcopy, vcopy = copy(x), copy(v)
        workspace = ODEWorkspace(model)
        out = similar(x)
        @test bilinear!(out, model.N, x, v) == model.N(x, v)
        @test_throws ArgumentError bilinear!(x, model.N, x, v)
        @test_throws ArgumentError bilinear!(@view(x[:]), model.N, x, v)
        @test_throws DimensionMismatch bilinear!(zeros(m+1), model.N, x, v)
        for Re in (200.0, 400.0)
            @test rhs!(out, model, x, Re, workspace) ≈ model.f(x, Re) rtol=1e-12
            expected = model.Df(x, Re)*v
            @test jvp!(out, model, x, v, Re, workspace) ≈ expected rtol=1e-12
            errors = [norm((model.f(x+h*v, Re)-model.f(x-h*v, Re))/(2h)-expected)/norm(expected)
                      for h in (1e-2, 1e-4, 1e-6)]
            # A centered difference is exact for a quadratic, apart from roundoff.
            @test maximum(errors) < 1e-6
            @test x == xcopy && v == vcopy
            aliased = copy(x)
            @test rhs!(aliased, model, aliased, Re, workspace) ≈ model.f(x, Re) rtol=1e-12
            aliased = copy(x)
            @test jvp!(aliased, model, aliased, v, Re, workspace) ≈ expected rtol=1e-12
            aliased = copy(v)
            @test jvp!(aliased, model, x, aliased, Re, workspace) ≈ expected rtol=1e-12
            @test_throws ArgumentError rhs!(workspace.weak, model, x, Re, workspace)
            @test_throws ArgumentError jvp!(out, model, workspace.weak, v, Re, workspace)
        end
        @test abs(dot(x, model.N(x))) < 1e-11*max(norm(x)*norm(model.N(x)), 1)
        @test dot(x, model.A2*x) < 0
        for sigma in (tx, tz, sx*sy*sz)
            @test model.f(apply_symmetry(sigma, model, x), 200.0) ≈
                  apply_symmetry(sigma, model, model.f(x, 200.0)) rtol=1e-11 atol=1e-12
            @test jvp!(out, model, apply_symmetry(sigma, model, x),
                       apply_symmetry(sigma, model, v), 200.0, workspace) ≈
                  apply_symmetry(sigma, model, model.Df(x, 200.0)*v) rtol=1e-11 atol=1e-12
        end
        # Reconstruction respects incompressibility and no-slip, including edge indices.
        for psi in model.Ψ
            for wall in (-1.0, 1.0), component in psi.u
                @test abs(component(0.37, wall, 0.21)) < 1e-11
            end
            divergence = xderivative(psi.u[1])(0.37, 0.13, 0.21) +
                         yderivative(psi.u[2])(0.37, 0.13, 0.21) +
                         zderivative(psi.u[3])(0.37, 0.13, 0.21)
            @test abs(divergence) < 1e-11
        end
        direct = model.N
        reference = dense_quadratic_reference(model.Ψ)
        @test direct(x, v) ≈ reference(x, v) rtol=1e-12
        rhs!(out, model, x, 200.0, workspace)
        jvp!(out, model, x, v, 200.0, workspace)
        @test (@inferred rhs!(out, model, x, 200.0, workspace)) === out
        @test (@inferred jvp!(out, model, x, v, 200.0, workspace)) === out
        @test @allocated(bilinear!(out, model.N, x, v)) == 0
        @test @allocated(rhs!(out, model, x, 200.0, workspace)) <= 256
        @test @allocated(jvp!(out, model, x, v, 200.0, workspace)) <= 256
    end
    for T in (Float32, Float64, Rational{Int})
        N = SparseBilinear([1,2], [2,1], [1,2], T[2,3], 2)
        x, y = T[1,2], T[3,4]
        @test bilinear!(similar(x), N, x, y) == N(x, y)
    end
end
