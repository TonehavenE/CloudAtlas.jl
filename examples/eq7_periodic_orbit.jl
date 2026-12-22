# Hopf bifurcation of the upper branch of EQ7 and the periodic orbit it creates, in the 19-dimensional
# J,K,L = 1,3,3 model at (Lx, Lz) = (2π, π).
#
#   julia --project=examples examples/eq7_periodic_orbit.jl

using CloudAtlas, LinearAlgebra, Printf, OrdinaryDiffEqTsit5

sx, sy, sz, tx, tz = halfbox_symmetries()
H = [sx*sy*sz, sz, tx*tz]
α, γ = 1.0, 2.0

# Start from the five-mode EQ7 at Re = 300 (see eq7_five_modes.jl) and solve in the larger model
five = ODEModel(α, γ, [1 0 0 1; 1 0 -2 1; 2 0 -2 2; 5 -1 -1 0; 6 1 -3 1], H; normalize=true)
model = ODEModel(α, γ, 1, 3, 3, H; normalize=true)
guess = nested_embedding(five, model) * [0.0192, 0.0906, -0.0153, -0.0865, -0.0221]
xlower, success = hookstepsolve(x -> model.f(x, 300.0), x -> model.Df(x, 300.0), guess, SearchParams(verbosity=0))
success || error("search failed")

# Follow the lower branch down to its critical Re, and step onto the upper branch along the null vector
ops = GeometryOperators(α, γ, model.B, model.A1, model.A2, FastQuadratic(model.N), model.Ψshear)
critical = locate_fold(ops, xlower, 300.0)
critical.converged || error("critical point not found")
Rc = 1/critical.ρ
@printf("\ncritical Re %.2f\n", Rc)
up = dot(critical.v, ops.Ψshear) > 0 ? critical.v : -critical.v
x = critical.x + 0.05*up

# Continue the upper branch up to R = 184, watching the leading complex pair of eigenvalues
leading_pair(x, R) = argmax(real, filter(λ -> imag(λ) > 1e-8, eigvals(model.Df(x, R))))
R = 184.0
λold = Rold = NaN
for Rn in range(Rc + 0.3, R; length=30)
    global x, λold, Rold
    x, converged = newton_equilibrium(ops, x, 1/Rn)
    converged || error("lost the upper branch at Re = $Rn")
    λ = leading_pair(x, Rn)
    if real(λold) < 0 < real(λ)
        s = real(λold)/(real(λold) - real(λ))
        @printf("Hopf bifurcation at Re %.1f, period 2π/ω = %.2f\n", Rold + s*(Rn - Rold), 2π/imag(λold + s*(λ - λold)))
    end
    λold, Rold = λ, Rn
end
@printf("upper branch at Re %.0f: wall shear %.4f, leading pair %.5f ± %.5fi\n", R, shear(x, model), reim(λold)...)

# Perturb the unstable equilibrium and integrate until the trajectory settles on the periodic orbit
sol = integrate_flow(model, x + 0.01*normalize(ones(length(x))), (0.0, 2000.0); R, saveat=0.25)
D = [shear(u, model) for u in sol.u]
peaks = [n for n in length(D)÷2:length(D)-1 if D[n-1] < D[n] >= D[n+1]]
Tguess = (sol.t[peaks[end]] - sol.t[peaks[1]])/(length(peaks) - 1)

# Converge the orbit by Newton shooting on the initial point and the period
identity = Symmetry(1, 1, 1)
xorbit, _, _, T, success = hookstepsolve_rpo(model, R, identity, sol.u[peaks[end]], Tguess, SearchParams(verbosity=0))
success || error("periodic orbit search failed")

flow(x) = integrate_flow(model, x, (0.0, T); R, saveat=T, reltol=1e-11, abstol=1e-11).u[end]
orbit = integrate_flow(model, xorbit, (0.0, T); R, saveat=T/100, reltol=1e-11, abstol=1e-11)
@printf("periodic orbit at Re %.0f: T = %.4f, |x(T) - x(0)| = %.1e, wall shear %.4f to %.4f\n",
        R, T, norm(flow(xorbit) - xorbit), extrema(shear(u, model) for u in orbit.u)...)

# Floquet multipliers: one is 1 (motion along the orbit); the orbit is stable if the others are inside the unit circle
M = CloudAtlas.Df_finitediff(flow, xorbit)
μ = sort(eigvals(M); by=abs, rev=true)
println("leading Floquet multipliers: ", round.(μ[1:3]; digits=4))
