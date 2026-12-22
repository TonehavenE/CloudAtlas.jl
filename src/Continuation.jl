# Natural continuation of equilibria in the Fourier wavenumbers α = 2π/Lx and γ = 2π/Lz at fixed R.
# To follow a solution many times through (α, γ), see the faster GeometryFamily in GeometryFamily.jl.

"""
    GeometryContinuationPoint

One point on a continuation curve in α or γ: the wavenumbers α, γ, the Reynolds number R, the
coefficients x, residual = norm(f(x,R)), the shear and dissipation rates (relative to laminar), and
whether the search converged. dissipation is NaN if it was not requested.
"""
Base.@kwdef struct GeometryContinuationPoint{T<:Real}
    α::T
    γ::T
    R::T
    x::Vector{T}
    residual::T
    shear::T
    dissipation::T
    converged::Bool
end

# The (normalize, orthogonalize) options that basisSet was called with to build model.Ψ
function basis_options(model::ODEModel)
    samples(ψ) = [u.coeff*u.p(y) for u in ψ.u for y in (-0.7, 0.1, 0.6)]
    for normalize in (false, true), orthogonalize in (false, true)
        Ψ = basisSet(model.α, model.γ, model.ijkl; normalize, orthogonalize)
        if all(samples(Ψ[n]) ≈ samples(model.Ψ[n]) for n in 1:length(Ψ))
            return (; normalize, orthogonalize)
        end
    end
    error("model was not built by basisSet")
end

"""
    remake_model(model; α=model.α, γ=model.γ, tw=is_tw(model))

Rebuild an ODEModel at new Fourier wavenumbers α, γ, with the same symmetries and the same basis
set: same ijkl, normalized or not, orthogonalized or not.
"""
function remake_model(model::ODEModel; α::Real=model.α, γ::Real=model.γ, tw::Bool=is_tw(model))
    normalize, orthogonalize = basis_options(model)
    α, γ = promote(float(α), float(γ))
    return ODEModel(α, γ, model.ijkl, model.H; normalize, orthogonalize, tw)
end

"""
    continue_equilibrium_geometry(model, x0, R, parameter, values; kwargs...)

Continue the equilibrium x0 of model at Reynolds number R through the given values of parameter,
:α or :γ. Rebuild the model at each value and solve f(x,R) = 0 by hookstep search. Return a vector
of GeometryContinuationPoints. This is natural continuation: it cannot pass a fold in α or γ.

Keyword arguments
  params = SearchParams()     parameters of the hookstep search
  predictor = :secant         guess from the last two solutions, or :constant to use the last one
  compute_dissipation = true  compute the dissipation rate of each solution
  stop_on_failure = true      stop at the first search that does not converge
"""
function continue_equilibrium_geometry(model::ODEModel, x0::AbstractVector, R::Real, parameter::Symbol, values;
                                       params=SearchParams(), predictor=:secant, compute_dissipation=true,
                                       stop_on_failure=true)
    parameter in (:α, :γ) || error("parameter must be :α or :γ")
    predictor in (:secant, :constant) || error("predictor must be :secant or :constant")

    T = float(eltype(x0))
    points = GeometryContinuationPoint{T}[]
    solved = Tuple{T, Vector{T}}[]           # (parameter value, x) of the converged points

    for value in values
        m = parameter == :α ? remake_model(model; α=value, tw=false) : remake_model(model; γ=value, tw=false)

        # predict x from the previous solutions
        xguess = isempty(solved) ? Vector{T}(x0) : solved[end][2]
        if predictor == :secant && length(solved) > 1
            (v0, xv0), (v1, xv1) = solved[end-1:end]
            v1 != v0 && (xguess = xv1 + (value - v1)/(v1 - v0)*(xv1 - xv0))
        end

        x, converged = hookstepsolve(x -> m.f(x,R), x -> m.Df(x,R), xguess, params)
        D = compute_dissipation ? dissipation_function(m.Ψ)(x) : T(NaN)
        push!(points, GeometryContinuationPoint{T}(; α=m.α, γ=m.γ, R, x, residual=norm(m.f(x,R)),
                                                   shear=shear(x, m), dissipation=D, converged))
        if converged
            push!(solved, (value, x))
        elseif stop_on_failure
            break
        end
    end
    return points
end

"""
    continue_α(model, x0, R, αs; kwargs...)
    continue_γ(model, x0, R, γs; kwargs...)

Continue an equilibrium in α or γ. See `continue_equilibrium_geometry` for the keyword arguments.
"""
continue_α(model, x0, R, αs; kwargs...) = continue_equilibrium_geometry(model, x0, R, :α, αs; kwargs...)
continue_γ(model, x0, R, γs; kwargs...) = continue_equilibrium_geometry(model, x0, R, :γ, γs; kwargs...)
