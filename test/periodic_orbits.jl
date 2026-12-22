using OrdinaryDiffEqTsit5

@testset "time stepping and periodic orbits" begin
    # Upper-branch EQ7 in the J,K,L = 1,3,3 model at Re = 184, just past its Hopf bifurcation (Re 178.3).
    # Found as in examples/eq7_periodic_orbit.jl, here from a point on the resulting orbit.
    α, γ = 1.0, 2.0
    H = [sx*sy*sz, sz, tx*tz]
    R = 184.0
    model = ODEModel(α, γ, 1, 3, 3, H; normalize=true)
    xguess = [0.2109, -0.0347, 0.098, 0.0312, -0.031, -0.1366, -0.0254, 0.0112, 0.0476, -0.0232, 0.0118,
              -0.0672, -0.0178, 0.0385, -0.0253, 0.037, 0.0247, -0.0244, 0.0003]
    accurate(x, T) = integrate_flow(model, x, (0.0, T); R, saveat=T, reltol=1e-11, abstol=1e-11).u[end]

    # cnab2 against the adaptive integrator, second order in Δt
    err(Δt) = norm(cnab2(xguess, model, R, Δt, round(Int, 5/Δt), round(Int, 5/Δt))[2][end, :] - accurate(xguess, 5.0))
    @test err(0.01) < 1e-4
    @test 3 < err(0.02)/err(0.01) < 5

    # every saved row is the state at its labelled time, starting from the initial condition
    t, X = cnab2(xguess, model, R, 0.01, 300, 100)
    @test t ≈ 0:3
    @test X[1, :] == xguess
    @test all(norm(X[n, :] - accurate(xguess, t[n])) < 1e-4 for n in 2:4)

    identity = Symmetry(1, 1, 1)
    x, ax, az, T, success = hookstepsolve_rpo(model, R, identity, xguess, 18.7, SearchParams(verbosity=0))
    @test success
    @test T ≈ 18.668 atol=1e-3
    @test ax == az == 0
    @test norm(model.f(x, R)) > 1e-3                 # not an equilibrium
    @test norm(accurate(x, T) - x) < 1e-7*norm(x)

    # One Floquet multiplier is 1, for the direction along the orbit; the rest are inside the unit circle.
    μ = sort(abs.(eigvals(CloudAtlas.Df_finitediff(x -> accurate(x, T), x))); rev=true)
    @test μ[1] ≈ 1 atol=1e-4
    @test μ[2] < 0.9
end
