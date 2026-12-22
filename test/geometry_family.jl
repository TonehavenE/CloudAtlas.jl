using CloudAtlas: derivative, shear

@testset "fast quadratic kernel" begin
    H = [sx * sy * sz, sz * tx * tz]
    for (rung, group, normalize) in (((1,1,3), H, false), ((1,2,3), H, true), ((1,1,1), Symmetry[], false))
        model = ODEModel(1.0, 2.0, rung..., group; normalize)
        Q = FastQuadratic(model.N)
        m = length(model)
        rng = MersenneTwister(417 + m)
        x = randn(rng, m)
        out = zeros(m)
        @test quadratic!(out, Q, x) ≈ model.N(x) rtol=1e-13
        @test add_quadratic_jacobian!(zeros(m, m), Q, x) ≈ derivative(model.N, x) rtol=1e-13
        @test sum(diff(Q.pairptr)) == length(Q.val) < length(model.N.val)
        @test_throws DimensionMismatch quadratic!(zeros(m + 1), Q, x)
    end
end

@testset "geometry family matches rebuilt models" begin
    H = [sx * sy * sz, sz * tx * tz]
    for (rung, group) in (((1,1,3), H), ((1,2,3), H), ((2,2,3), [sz]))
        family = GeometryFamily(rung..., group)
        @test family.fit_residual < 1e-11
        for (α, γ) in ((1.0, 2.0), (0.57, 1.23), (1.234, 2.345)), normalize in (false, true)
            model = ODEModel(α, γ, rung..., group; normalize)
            ops = family(α, γ; normalize)
            m = length(model)
            x = randn(MersenneTwister(5 + m), m)
            @test ops.B ≈ model.B rtol=1e-11
            @test ops.A1 ≈ model.A1 rtol=1e-11
            @test ops.A2 ≈ model.A2 rtol=1e-11
            @test quadratic!(zeros(m), ops.N, x) ≈ model.N(x) rtol=1e-10
            @test shear(x, ops) ≈ shear(x, model) rtol=1e-12
            fast = FamilyEvaluator(family)(α, γ; normalize)
            @test fast.B == ops.B && fast.A1 == ops.A1 && fast.A2 == ops.A2 && fast.Ψshear == ops.Ψshear
            @test quadratic!(zeros(m), fast.N, x) ≈ quadratic!(zeros(m), ops.N, x) rtol=1e-14
            @test add_quadratic_jacobian!(zeros(m, m), fast.N, x) ≈ add_quadratic_jacobian!(zeros(m, m), ops.N, x) rtol=1e-14
        end
    end
end

@testset "chunked polynomial fit" begin
    rng = MersenneTwister(31)
    X = randn(rng, 9, 4)
    C = [randn(rng, 4, 3) zeros(4, 2) [1.0, 0, 0, 2.0]]
    samples = X * C
    whole, r1 = CloudAtlas._polynomial_fit(samples, X, collect(1:6), 1e-8)
    parts, r2 = CloudAtlas._polynomial_fit(samples, X, collect(1:6), 1e-8; chunk = 2)
    @test parts.coeffs ≈ whole.coeffs rtol=1e-12
    @test Matrix(parts.coeffs)' ≈ C rtol=1e-12
    @test r1 < 1e-14 && r2 < 1e-14
    @test count(!iszero, parts.coeffs) == 3 * 4 + 2
end

@testset "fold solve" begin
    H = [sx * sy * sz, sz * tx * tz]
    # Nagata lower branch of the unnormalized (1,1,3) model at Re=200, α=1, γ=2.
    x200 = [0.16764501288755593, -0.01855242921365485, 0.4864080005085784, -0.0975947764945736,
            -0.03411986465193964, -0.010665050995988877, -0.017317132715490215, 0.020113317576430853,
            -0.03572908830555779, -0.00880947869734885, -0.018431734705955438, -0.04736482536709749,
            -0.04609045295848211, -0.031579166972387676, 0.0010374376319902596, 0.01601957689369764,
            0.07702704689814435]
    family = GeometryFamily(1, 1, 3, H)
    ops = family(1.0, 2.0; normalize = false)
    x, converged = newton_equilibrium(ops, x200, 1 / 200)
    @test converged
    @test norm(x - x200) < 1e-8

    fold = locate_fold(ops, x, 200.0)
    @test fold.converged
    @test 1 / fold.ρ ≈ 173.24 atol=0.01
    @test shear(fold.x, ops) ≈ 2.768 atol=0.001

    # Independently check a warm-started fold at a new box against a rebuilt model.
    α, γ = 1.05, 2.1
    moved = fold_solve(family(α, γ; normalize = false), fold.x, fold.v, fold.ρ)
    model = ODEModel(α, γ, 1, 1, 3, H)
    Re = 1 / moved.ρ
    @test moved.converged
    @test norm(model.f(moved.x, Re)) < 1e-9
    singular = svdvals(model.Df(moved.x, Re))
    @test singular[end] < 1e-9 * singular[end-1]
    @test abs(1 / moved.ρ - 1 / fold.ρ) > 1e-3   # the box change really moved the fold
end
