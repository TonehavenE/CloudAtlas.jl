using Test
using Polynomials
using LinearAlgebra
using Random

using CloudAtlas

sx = Symmetry(-1, 1, 1)
sy = Symmetry(1, -1, 1)
sz = Symmetry(1, 1, -1)
tx = Symmetry(1, 1, 1, 1//2, 0//1)
tz = Symmetry(1, 1, 1, 0//1, 1//2)

@testset "CloudAtlas Tests" begin
    @time @testset "Polynomials" begin
        @test polyparity(Polynomial([1])) == 1
    end

    @time @testset "Fourier Modes" begin
        f = FourierMode{Float64}()
        @test compatible(f, f)
    end

    @time @testset "Basis Components" begin
        f = FourierMode(1, 1, 1)
        b = BasisComponent(1, f, f, Polynomial([1, 0, -1], :y), 0)
        @test compatible(b, b)
    end

    @time @testset "Exact rational basis" begin
        T = Rational{BigInt}
        ijkl = basisIndices(1, 1, 3, [sx*sy*sz, sz*tx*tz])
        Ψ = basisSet(T(1), T(2), ijkl)

        @test length(Ψ) == 17
        @test eltype(Ψ) == BasisFunction{T}
        @test all(ψ -> all(component -> component.p.coeffs isa Vector{T}, ψ.u), Ψ)
        @test innerproduct(Ψ[1], dotgrad(Ψ[1], Ψ[1])) isa T
    end

    @time @testset "Hookstep search on simple 2d function " begin
        f(x) = [x[1]^2 + x[2]^2 - 1; x[1] - x[2]]
        Df(x) = [2x[1] 2x[2] ; 1 -1]
        
        xguess = [2; 0]
        xsolution = [1/sqrt(2); 1/sqrt(2)]
        xsolve, success = hookstepsolve(f, Df, xguess)

        @test norm(xsolve-xsolution) < 1e-10
    end

    @time @testset "Deflated hookstep search on simple 2d function" begin
        f(x) = [x[1]^2 + x[2]^2 - 1; x[1] - x[2]]
        Df(x) = [2x[1] 2x[2] ; 1 -1]
        root = [1/sqrt(2); 1/sqrt(2)]
        g, Dg = deflate(f, Df, [root])

        x, h = [0.3; -0.2], 1e-6
        @test norm((g(x + [h; 0]) - g(x - [h; 0])) / 2h - Dg(x)[:, 1]) < 1e-6
        xsolve, success = hookstepsolve(g, Dg, [0.5; 0.4])
        @test success && norm(xsolve + root) < 1e-8
    end

    @time @testset "Shift symmetry detection" begin
        H_no_shift = [sx*sy*sz]
        H_shift_x = [tx]
        H_shift_z = [tz]
        H_shift_both = [tx*tz]

        @test !has_shift_symmetry(H_no_shift, :x)
        @test !has_shift_symmetry(H_no_shift, :z)
        @test has_shift_symmetry(H_shift_x, :x)
        @test has_shift_symmetry(H_shift_z, :z)
        @test has_shift_symmetry(H_shift_both, :x)
        @test has_shift_symmetry(H_shift_both, :z)

        # Cx[i,j] = <Ψi, ∂Ψj/∂x>. Let σ be in H, so σΨ = Ψ, with σ an isometry of <,>. If σ flips x then
        # ∂x(σu) = -σ(∂x u), so <Ψi, ∂xΨj> = <σΨi, σ∂xΨj> = -<Ψi, ∂xΨj> = 0: such solutions cannot drift in x,
        # and there is no phase to fix. Shifts commute with ∂x and don't constrain Cx. Same for z and Cz.
        α, γ = 1.0, 2.0
        for H in ([sx*sy*sz], [sx*sy*sz, sz*tx*tz], [sx*sy], [sz], [sy*tx], [tx], [tz], [tx*tz])
            model = ODEModel(α, γ, 2, 2, 1, H; tw=true)
            @test model.keep_cx == !any(σ -> σ.sx == -1, H)
            @test model.keep_cz == !any(σ -> σ.sz == -1, H)
        end
    end

    @time @testset "Phase constraint sanity" begin
        Random.seed!(1234)
        α, γ = 1.0, 2.0
        H = [sx*sy*sz]

        model = ODEModel(α, γ, 1, 1, 1, H; tw=true)
        m = length(model.Ψ)

        xref = randn(m)
        xref ./= norm(xref)
        xs = [randn(m) for _ in 1:10]

        if model.keep_cx
            old_vals = [dot(model.Cx * x, x) for x in xs]
            @test maximum(abs.(old_vals)) < 1e-8

            new_vals = [dot(model.Cx * xref, x - xref) for x in xs]
            @test maximum(abs.(new_vals)) > 1e-10
        end

        if model.keep_cz
            old_vals = [dot(model.Cz * x, x) for x in xs]
            @test maximum(abs.(old_vals)) < 1e-8

            new_vals = [dot(model.Cz * xref, x - xref) for x in xs]
            @test maximum(abs.(new_vals)) > 1e-10
        end
    end

    @time @testset "ODEModel evaluation on known equilibrium" begin

        # set up ODE model for some tests
        α, γ = 1.0, 2.0             # Fourier wavenumbers α, γ = 2π/Lx, 2π/Lz
        H = [sx*sy*sz, sz*tx*tz]    # Generators of the symmetric subspace of the Nagata eqb
        J,K,L = 1,1,3               # Bounds on Fourier modes (J,K) and wall-normal polynomials (L)
        R = 200.0
        
        # ODE eqb version of Nagata lower branch, computed for PRL
        xeqb = [0.16764501289529937, -0.018552429231415948, 0.48640800040772025, -0.09759477649001111,
                -0.03411986464200022, -0.010665050862032609, -0.01731713276665348, 0.020113317487885345,
                -0.03572908824700301, -0.008809478655993888, -0.018431734698126298, -0.04736482532692928,
                -0.04609045287990289, -0.03157916691896989, 0.0010374375712356061, 0.01601957685174594,
                 0.07702704667134751]
        
        model = ODEModel(α, γ, J, K, L, H)  # Form ODE model via Galerkin projection

        @test norm(model.f(xeqb, R))/norm(xeqb) < 1e-10
        @test model_resolution(model) == (J = J, K = K, L = L)

        model_copy = remake_model(model; alpha = α, gamma = γ)
        @test length(model_copy) == length(model)
        @test model_copy.α == model.α
        @test model_copy.γ == model.γ

        branch = continue_gamma(
            model,
            xeqb,
            R,
            [γ];
            params = SearchParams(; ftol = 1e-8, verbosity = 0),
            compute_dissipation = false,
        )
        @test length(branch) == 1
        @test branch[1].converged
        @test branch[1].parameter == :gamma
        @test branch[1].gamma == γ
        @test branch[1].relative_residual < 1e-10
        @test isnan(branch[1].dissipation)

    end

    @time @testset "ODEModel on an arbitrary set of basis elements" begin
        α, γ = 1.0, 2.0
        H = [sx*sy*sz, sz*tx*tz]
        ijkl = basisIndices(1, 1, 3, H)
        full = ODEModel(α, γ, 1, 1, 3, H)
        same = ODEModel(α, γ, ijkl, H)
        x = collect(range(-0.1, 0.1; length = size(ijkl, 1)))
        @test same.f(x, 200.0) ≈ full.f(x, 200.0)

        keep = [n for n in axes(ijkl, 1) if abs(ijkl[n, 3]) + ijkl[n, 4] <= 3]   # not a rectangular J, K, L set
        sub = ODEModel(α, γ, ijkl[keep, :], H)
        @test length(sub) == length(keep)
        @test sub.B ≈ full.B[keep, keep]
        @test sub.A2 ≈ full.A2[keep, keep]
    end

    @time @testset "Orthonormal basis" begin
        α, γ = 1.0, 2.0
        Ψ = basisSet(α, γ, 2, 2, 5; orthogonalize = true, normalize = true)
        @test [innerproduct(p, q) for p in Ψ, q in Ψ] ≈ I atol = 1e-12

        # orthogonalize alone does not rescale, and is exact in rational arithmetic
        T = Rational{BigInt}
        Q = basisSet(T(1), T(2), 1, 1, 5; orthogonalize = true)
        G = [innerproduct(p, q) for p in Q, q in Q]
        @test eltype(G) == T
        @test isdiag(G) && all(>(0), diag(G))
        @test Q[1].u[1].p == basisSet(T(1), T(2), 1, 1, 5)[1].u[1].p
        F = basisSet(1.0, 2.0, 1, 1, 5; orthogonalize = true)
        @test [innerproduct(p, q) for p in F, q in F] ≈ Float64.(G)

        rng = MersenneTwister(1)
        pts = [(2π * rand(rng), 2rand(rng) - 1, π * rand(rng)) for _ in 1:5]
        div(ψ, p) = xderivative(ψ.u[1])(p...) + yderivative(ψ.u[2])(p...) + zderivative(ψ.u[3])(p...)
        @test maximum(abs(div(ψ, p)) for ψ in Ψ, p in pts) < 1e-10
        @test maximum(maximum(abs.(ψ(x, y, z))) for ψ in Ψ, (x, _, z) in pts, y in (-1.0, 1.0)) < 1e-10

        # Same Galerkin model in new coordinates: Nagata eqb of the explicit basis maps to an eqb.
        H = [sx*sy*sz, sz*tx*tz]
        old = ODEModel(α, γ, 1, 1, 3, H)
        new = ODEModel(α, γ, 1, 1, 3, H, orthogonalize = true, normalize = true)
        @test new.B ≈ I atol = 1e-12
        R = 200.0
        xguess = [0.105, -0.0539, 0.388, -0.0172, -0.0133, 0.0113, -0.00706, 0.0240, -0.0344, -0.00868,
                  -0.01264, -0.0234, -0.0320, -0.0180, -0.00464, 0.0106, 0.0235]
        xold, _ = hookstepsolve(x -> old.f(x, R), x -> old.Df(x, R), xguess)
        C = [innerproduct(p, q) for p in new.Ψ, q in old.Ψ]
        xnew = C * xold
        @test norm(xnew) ≈ sqrt(dot(xold, old.B * xold))
        @test norm(new.f(xnew, R)) < 1e-8 * norm(xnew)
        @test sort(eigvals(new.Df(xnew, R)), by = λ -> (real(λ), imag(λ))) ≈
              sort(eigvals(old.Df(xold, R)), by = λ -> (real(λ), imag(λ)))
    end

    @time @testset "Hookstep Solve for equilibrium of ODEModel" begin
        α, γ = 1.0, 2.0             # Fourier wavenumbers α, γ = 2π/Lx, 2π/Lz
        H = [sx*sy*sz, sz*tx*tz]    # Generators of the symmetric subspace of the Nagata eqb
        J,K,L = 1,1,3               # Bounds on Fourier modes (J,K) and wall-normal polynomials (L)
        R = 200.0                   # Reynolds number

        model = ODEModel(α, γ, J, K, L, H)  # Form ODE model via Galerkin projection

        # Projection of Nagata eqb used as initial guess for ODE eqb. Computed for PRL
        xguess = [0.105, -0.0539, 0.388, -0.0172, -0.0133, 0.0113, -0.00706, 0.0240, -0.0344, -0.00868,
                  -0.01264, -0.0234, -0.0320, -0.0180, -0.00464, 0.0106, 0.0235]
        xeqb = [0.16764501289529937, -0.018552429231415948, 0.48640800040772025, -0.09759477649001111,
                -0.03411986464200022, -0.010665050862032609, -0.01731713276665348, 0.020113317487885345,
                -0.03572908824700301, -0.008809478655993888, -0.018431734698126298, -0.04736482532692928,
                -0.04609045287990289, -0.03157916691896989, 0.0010374375712356061, 0.01601957685174594,
                 0.07702704667134751]

        f = x -> model.f(x,R)
        Df = x -> model.Df(x,R)
        xsoln, success = hookstepsolve(f, Df, xguess)
        @test norm(xsoln - xeqb)/norm(xeqb) < 1e-08
    end

    @time @testset "Hookstep Solve for equilibrium of ODEModel, normalized" begin
        α, γ = 1.0, 2.0             # Fourier wavenumbers α, γ = 2π/Lx, 2π/Lz
        H = [sx*sy*sz, sz*tx*tz]    # Generators of the symmetric subspace of the Nagata eqb
        J,K,L = 1,1,3               # Bounds on Fourier modes (J,K) and wall-normal polynomials (L)
        R = 200.0                   # Reynolds number
        
        model = ODEModel(α, γ, J, K, L, H, normalize=true)  # Form ODE model via Galerkin projection
        params = SearchParams(; δ=0.01)
        
        # Projection of Nagata eqb used as initial guess for ODE eqb. Computed for PRL
        xguess = [0.117, -0.0402, 0.201, -0.00779, -0.0158, 0.00719, -0.00551, 0.0126, -0.0281,
                  -0.00619, -0.0102, -0.0121, -0.0144, -0.0222, -0.00386, 0.01876, 0.0229]

        xeqb = [0.18509767944776034, -0.013810193934778796, 0.2511800112873277, -0.04399074169151473,
                 -0.04069031295467911, -0.0068103678652483395, -0.013519832908378151, 0.01058687307496652,
                 -0.02917267839495075, -0.006278485885577374, -0.014925151720599003, -0.024459090632393224,
                 -0.020775222591909327, -0.038982169958350785, 0.0008634078112314248, 0.02842834644157768,
                  0.07523725576071376]

        f = x -> model.f(x,R)
        Df = x -> model.Df(x,R)
        xsoln, success = hookstepsolve(f, Df, xguess, params)
        @test norm(xsoln - xeqb)/norm(xeqb) < 1e-08
    end

    include("shear_dissipation.jl")
    include("periodic_orbits.jl")
    include("galerkin_diagnostics.jl")
    include("ode_model_sparse_assembly.jl")
    include("ode_kernels.jl")
    include("geometry_family.jl")
    include("energy_coordinates.jl")
    include("loop_diagnostics.jl")
end
