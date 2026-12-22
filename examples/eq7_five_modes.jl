# EQ7 of plane Couette flow at (Lx, Lz) = (2π, π) as an equilibrium of a five-dimensional model.
#
#   julia --project=examples examples/eq7_five_modes.jl

using CloudAtlas, LinearAlgebra, Printf

sx, sy, sz, tx, tz = halfbox_symmetries()
H = [sx*sy*sz, sz, tx*tz]
α, γ = 1.0, 2.0
R = 300.0

ijkl = [1  0  0 1                   # one row i,j,k,l for each basis function
        1  0 -2 1
        2  0 -2 2
        5 -1 -1 0
        6  1 -3 1]
model = ODEModel(α, γ, ijkl, H; normalize=true)

for n in 1:length(model)
    println("Ψ$(ijkl[n,:]) = $(psistr(model.Ψ[n]))")
end

guess = [0.02, 0.09, -0.015, -0.09, -0.02]
x, success = hookstepsolve(x -> model.f(x, R), x -> model.Df(x, R), guess, SearchParams(verbosity=0))
success || error("search failed")

println("\nequilibrium at Re = $R: x = ", round.(x; digits=5))
@printf("wall shear (laminar = 1): %.4f\n", shear(x, model))
println("eigenvalues: ", round.(eigvals(model.Df(x, R)); digits=4))

ops = GeometryOperators(α, γ, model.B, model.A1, model.A2, FastQuadratic(model.N), model.Ψshear)
critical = locate_fold(ops, x, R)
critical.converged || error("critical point not found")
@printf("critical Re %.2f, wall shear there %.4f\n", 1/critical.ρ, shear(critical.x, ops))
