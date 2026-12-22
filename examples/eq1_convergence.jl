# Critical Reynolds number of the Nagata equilibrium (EQ1) at (Lx, Lz) = (2π, π) as the truncation J,K,L grows.
#
#   julia --project=examples examples/eq1_convergence.jl

using CloudAtlas, LinearAlgebra, Printf

sx, sy, sz, tx, tz = halfbox_symmetries()
H = [sx*sy*sz, sz*tx*tz]            # symmetries of the Nagata equilibrium
α, γ = 1.0, 2.0                     # Fourier wavenumbers 2π/Lx, 2π/Lz
R = 200.0

build(J, K, L) = redirect_stdout(() -> ODEModel(α, γ, J, K, L, H; normalize=true), devnull)
operators(m) = GeometryOperators(m.α, m.γ, m.B, m.A1, m.A2, FastQuadratic(m.N), m.Ψshear)

# Channelflow field of the equilibrium projected onto the 17-dimensional J,K,L = 1,1,3 model
model = build(1, 1, 3)
x = [0.117, -0.0402, 0.201, -0.00779, -0.0158, 0.00719, -0.00551, 0.0126, -0.0281,
     -0.00619, -0.0102, -0.0121, -0.0144, -0.0222, -0.00386, 0.01876, 0.0229]

println(" J K L    m   shear at Re=200   critical Re   shear at critical Re")
for (J, K, L) in ((1,1,3), (1,2,3), (2,2,5), (2,3,5), (2,3,7), (3,5,9))
    # solve at Re = 200, starting from the solution of the previous, smaller model
    global x, model
    larger = build(J, K, L)
    guess = nested_embedding(model, larger) * x
    x, success = hookstepsolve(x -> larger.f(x, R), x -> larger.Df(x, R), guess, SearchParams(verbosity=0))
    success || error("search failed at J,K,L = $J,$K,$L")
    model = larger

    # follow the solution down in Re to the saddle-node bifurcation where it appears
    ops = operators(model)
    critical = locate_fold(ops, x, R)
    critical.converged || error("critical point not found at J,K,L = $J,$K,$L")
    @printf(" %d %d %d  %3d      %.4f          %.3f          %.4f\n",
            J, K, L, length(model), shear(x, model), 1/critical.ρ, shear(critical.x, ops))
end
