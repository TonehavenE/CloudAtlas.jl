# CloudAtlas.jl
Julia package for algebraic ODE representations of Navier-Stokes in planar shear flows

CloudAtlas builds a Galerkin projection of plane Couette flow onto divergence-free, no-slip basis
functions within a chosen symmetry subspace. The result is a small system `dx/dt = f(x, Re)` whose
equilibria, traveling waves and periodic orbits can be computed and continued on a laptop.

## Installation

CloudAtlas needs Julia 1.12 or later.

```julia
using Pkg
Pkg.add(url="https://github.com/johnfgibson/CloudAtlas.jl")
```

## Example: the Nagata equilibrium in 17 dimensions

```julia
using CloudAtlas, LinearAlgebra

sx, sy, sz, tx, tz = halfbox_symmetries()
α, γ = 1.0, 2.0                     # Fourier wavenumbers 2π/Lx, 2π/Lz
J, K, L = 1, 1, 3                   # bounds on Fourier modes (J,K) and wall-normal polynomials (L)
H = [sx*sy*sz, sz*tx*tz]            # generators of the equilibrium's symmetry group
model = ODEModel(α, γ, J, K, L, H, normalize=true)

R = 200.0
xguess = [0.117, -0.0402, 0.201, -0.00779, -0.0158, 0.00719, -0.00551, 0.0126, -0.0281,
          -0.00619, -0.0102, -0.0121, -0.0144, -0.0222, -0.00386, 0.01876, 0.0229]
x, success = hookstepsolve(x -> model.f(x,R), x -> model.Df(x,R), xguess, SearchParams(verbosity=0))

norm(model.f(x,R))                  # 7e-14
shear(x, model)                     # 2.1927, wall shear rate relative to laminar flow
eigvals(model.Df(x,R))              # stability; the leading pair is 0.0940 ± 0.1638i
```

## More examples

Each script in [examples](./examples) runs in under a minute. Set up their environment once with

```bash
julia --project=examples -e 'using Pkg; Pkg.instantiate()'
```

   1. [eq1_convergence.jl](./examples/eq1_convergence.jl) Critical Reynolds number of the Nagata equilibrium as the truncation grows from 17 to 367 dimensions.
   1. [eq7_five_modes.jl](./examples/eq7_five_modes.jl) The equilibrium EQ7 in a model with five hand-picked basis functions.
   1. [eq7_periodic_orbit.jl](./examples/eq7_periodic_orbit.jl) Hopf bifurcation of EQ7 in a 19d model, and the periodic orbit it creates with its period and Floquet multipliers.

Preliminary documentation (Julia notebooks)
   1. [find-eqb.ipynb](./notebooks/find-eqb.ipynb) Find an 17d ODE representation of the Nagata equilibrium at Re=200.
   1. [continue-eqb.ipynb](./notebooks/continue-eqb.ipynb) Continue a 44d ODE representation of the Nagata equilibrium in Reynolds number.

## Optional features

These load automatically with the packages they need:

| Load | To get |
|---|---|
| `OrdinaryDiffEqTsit5` or `DifferentialEquations` | `integrate_flow`, `hookstepsolve_rpo` |
| `CairoMakie` | 2d plots, such as `velocity_fields` and `animate_flow` |
| `GLMakie`, `NCDatasets` and `FastChebInterp` | 3d plots, such as `flowfield3d` |

CloudAtlas does not depend on Channelflow. To run Channelflow programs from Julia, install
[ChannelflowWrapper.jl](https://github.com/TonehavenE/ChannelflowWrapper.jl) separately. The C++ programs in
[chflow-programs](./chflow-programs) project Channelflow fields onto CloudAtlas basis sets.

## Tests

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```
