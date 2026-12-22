module CloudAtlas

using Polynomials
using StaticArrays
using OffsetArrays
using LinearAlgebra
using SparseArrays
using StringBuilders
import Base: *, -, zero, intersect
import LinearAlgebra: norm
import Polynomials: derivative
import SparseArrays: sparse

include("Symmetries.jl")

export Symmetry, symmetric, symmetry_sign, halfbox_symmetries, has_shift_symmetry

include("SparseBilinear.jl")

export SparseBilinear, sparse

include("BasisFunctions.jl")

export FourierMode, BasisComponent, BasisFunction, compatible, isorthogonal, innerproduct, derivative, xderivative, yderivative, zderivative, *, zero, regularize, laplacian, dotgrad, fourierIndices, basisIndices, basisSet, estr, Estr, ustr, psistr, legendrePolynomials, chebyshevPolynomials, xreflection, yreflection, zreflection, xtranslationLx2, ztranslationLz2, vex, norm, norm2, loworder, ijkl2file, save, polyparity, basis_index_dict, changebasis

include("ODEModels.jl")

export ODEModel, shear_function, dissipation_function, dissipation_term, cnab2, shear, length, is_tw
export apply_symmetry, apply_continuous_shift, g_rpo_with_ref
export build_dissipation_matrix, power_input, dissipation_rate

include("ODEKernels.jl")
export bilinear!, ODEWorkspace, jvp!

include("GeometryFamily.jl")
export FastQuadratic, quadratic!, add_quadratic_jacobian!
export GeometryFamily, FamilyEvaluator, GeometryOperators, equilibrium_residual, equilibrium_jacobian
export newton_equilibrium, locate_fold, fold_solve

include("EnergyCoordinates.jl")
export EnergyCoordinates, EnergyWorkspace, to_energy, from_energy, energy_rhs!, energy_jvp!

include("GalerkinDiagnostics.jl")

export weak_residual, weak_jacobian, physical_norm, dual_norm
export roll_streak_wave_labels, roll_streak_wave_energies, horizontal_energies
export quadratic_form_contributions, aggregate_nonlinear_transfers
export cumulative_transfer_fraction, structural_identity_report
export liftability_diagnostics

include("LoopDiagnostics.jl")
export nested_embedding, MetricProjection, project_coefficients, project_state
export periodic_time_derivative, loop_defect_diagnostics

include("Hookstep.jl")

export hookstepsolve, hookstepsolve_tw, hookstepsolve_rpo, SearchParams, deflate

include("Continuation.jl")

export GeometryContinuationPoint, remake_model, continue_equilibrium_geometry, continue_α, continue_γ

include("TWModels.jl")

export TWModel, ODEState, save_sigma, extract_components, state_to_xi, xi_to_state, save_state

include("Guessing.jl")

export SolutionFingerprint, fingerprint, is_distinct
export random_guess, shear_target_guess, shear_dominant_indices, shear_band_guess, build_guess

# ====================================================================================
# VISUALIZATION API
# These types and function names are defined here so they can be exported.
# The implementation of the plotting functions is loaded conditionally 
# in ext/CloudAtlasVisualizationExt.jl when CairoMakie is loaded.

"""
    PlotSettings
Configuration for velocity field plots.
"""
Base.@kwdef struct PlotSettings
    num_points::Int = 30
    arrow_scale::Float64 = 0.5
    arrow_lengthscale::Float64 = 0.8
    arrow_tiplength::Float64 = 14.0   # Values in pixels 
    arrow_tipwidth::Float64 = 14.0    # Values in pixels
    arrow_shaftwidth::Float64 = 2.0   # Value in pixels
    colormap = :RdBu
    fig_size::Tuple{Int,Int} = (900, 1200)
end

"""
    VelocityField(model, x; add_baseflow=false, cx=0.0, cz=0.0, t=0.0)

The velocity field with coefficients x: vf(:u, x, y, z) returns the u component at a point, and likewise
for :v, :w. The field is shifted by (cx*t, cz*t), and add_baseflow=true adds the laminar flow u = y.
"""
struct VelocityField{T<:Real, M}
    Ψ::Vector{BasisFunction{T}}
    x::Vector{T} # The coefficient vector
    model::M
    add_baseflow::Bool
    # Fields for Traveling Wave shifting
    cx::T
    cz::T
    t::T
    
    function VelocityField(model::ODEModel{T}, x::Vector{T}; 
                           add_baseflow::Bool=false, cx::Real=0.0, cz::Real=0.0, t::Real=0.0) where T<:Real
        new{T, typeof(model)}(model.Ψ, x, model, add_baseflow, T(cx), T(cz), T(t))
    end
end

# Evaluate velocity component at a point
function (vf::VelocityField)(component::Symbol, x::Real, y::Real, z::Real)
    # Apply Galilean transformation (shift to moving frame)
    x_shifted = x - vf.cx * vf.t
    z_shifted = z - vf.cz * vf.t

    # Evaluate perturbation at shifted coordinates
    idx = component == :u ? 1 : (component == :v ? 2 : 3)
    
    perturbation = sum(vf.Ψ[i].u[idx](x_shifted, y, z_shifted) * vf.x[i] for i in eachindex(vf.x))
    
    if vf.add_baseflow && component == :u
        return perturbation + y
    else
        return perturbation
    end
end

# Define function stubs for the plotting commands.
# The extension will add methods to these specific functions.
"""
    plot_xz_plane!(ax, vf, settings; ...)

Plot (u,w) in an xz-plane. Load CairoMakie first.
"""
function plot_xz_plane! end

"""
    plot_xy_plane!(ax, vf, settings; ...)

Plot (u,v) in an xy-plane. Load CairoMakie first.
"""
function plot_xy_plane! end

"""
    plot_yz_plane!(ax, vf, settings; ...)

Plot (w,v) as arrows and u as color in a yz-plane. Load CairoMakie first.
"""
function plot_yz_plane! end

"""
    velocity_fields(model, x; ...)

Plot the velocity field with coefficients x in three planes. Load CairoMakie first.
"""
function velocity_fields end

"""
    velocity_fields_dns(root; ...)

Plot a DNS velocity field from the files root_u_xy.asc, etc., written by Channelflow. Load CairoMakie first.
"""
function velocity_fields_dns end

"""
    velocity_fields_comparison(model, x, root; ...)

Plot a velocity field of the model next to one from DNS. Load CairoMakie first.
"""
function velocity_fields_comparison end

"""
    animate_flow(model, sol, filename; ...)

Animate a solution returned by `integrate_flow`. Load CairoMakie first.
"""
function animate_flow end

"""
    plot_id_series(model, sol, D_matrix; filename)

Plot power input and dissipation in time and against each other. Load CairoMakie first.
"""
function plot_id_series end

"""
    animate_tw_fluctuations(model, state, filename; ...)

Animate the x-dependent part of a traveling wave. Load CairoMakie first.
"""
function animate_tw_fluctuations end

"""
    plot_coefficient_evolution(model, sol; filename)

Plot the magnitudes of all coefficients in time. Load CairoMakie first.
"""
function plot_coefficient_evolution end

"""
    plot_stability_spectrum(model, state, Re; filename)

Plot the eigenvalues of an equilibrium or traveling wave. Load CairoMakie first.
"""
function plot_stability_spectrum end


# GLMakie extension stubs (3D visualizations)
"""
    animate_flow_3d(model, sol, filename; ...)

Animate a solution returned by `integrate_flow` as 3d contours. Load GLMakie, NCDatasets and FastChebInterp first.
"""
function animate_flow_3d end

"""
    animate_flow_3d_comparison(model, sol, dns_dir, filename; ...)

Same, next to DNS fields in dns_dir. Load GLMakie, NCDatasets and FastChebInterp first.
"""
function animate_flow_3d_comparison end

"""
    flowfield3d(model, x; ...)

Plot 3d contours of u, v, w. Load GLMakie, NCDatasets and FastChebInterp first.
"""
function flowfield3d end

"""
    flowfield3d_comparison(model, x, dns_file; ...)

Same, next to a DNS field in NetCDF format. Load GLMakie, NCDatasets and FastChebInterp first.
"""
function flowfield3d_comparison end

"""
    flowfield3d_u_comparison(model, x, dns_file; ...)

Same, for u only. Load GLMakie, NCDatasets and FastChebInterp first.
"""
function flowfield3d_u_comparison end


# EXPORTS
export PlotSettings, VelocityField
export plot_xz_plane!, plot_xy_plane!, plot_yz_plane!
export velocity_fields, velocity_fields_dns, velocity_fields_comparison, animate_flow, plot_id_series, animate_tw_fluctuations, plot_coefficient_evolution, plot_stability_spectrum
export animate_flow_3d, animate_flow_3d_comparison, flowfield3d, flowfield3d_comparison, flowfield3d_u_comparison

# ====================================================================================
# TIME INTEGRATION
# Implemented in ext/CloudAtlasDiffEqExt.jl.

"""
    integrate_flow(model, x0, tspan; R=400.0, saveat=0.5, kwargs...)

Integrate dx/dt = f(x,R) from x0 over tspan = (t0, t1). Return the solution sol, with states sol.u at
times sol.t. Load OrdinaryDiffEqTsit5 or DifferentialEquations first.
"""
function integrate_flow end
export integrate_flow

end # module CloudAtlas
