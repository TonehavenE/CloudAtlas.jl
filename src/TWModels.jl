# Traveling waves: solutions x of f_tw(x, cx, cz, R) = 0 that drift with wave speeds cx, cz.

"""
    TWModel(α, γ, J, K, L, H; normalize=false, orthogonalize=false)

Return an ODEModel with the traveling-wave fields set, same as `ODEModel(...; tw=true)`.
"""
TWModel(α, γ, J, K, L, H; kwargs...) = ODEModel(α, γ, J, K, L, H; tw=true, kwargs...)

"""
    ODEState(x, cx, cz)

Coefficients x of a traveling wave and its wave speeds cx, cz. For an equilibrium, use ODEState(x),
which sets cx and cz to nothing.
"""
struct ODEState{T<:Real}
    x::Vector{T}
    cx::Union{T, Nothing}
    cz::Union{T, Nothing}
end

ODEState(x::Vector{T}) where {T<:Real} = ODEState{T}(x, nothing, nothing)
ODEState(x::Vector{T}, cx::T, cz::T) where {T<:Real} = ODEState{T}(x, cx, cz)

"""
    extract_components(state::ODEState)

Return x, cx, cz, with zero for wave speeds that are nothing.
"""
function extract_components(state::ODEState)
    T = eltype(state.x)
    cx = state.cx === nothing ? zero(T) : state.cx
    cz = state.cz === nothing ? zero(T) : state.cz
    return state.x, cx, cz
end

"""
    extract_components(xi, model)

Return x, cx, cz from the vector xi = [x; (cx); (cz)] used in traveling-wave searches, with zero for
wave speeds that are not in xi.
"""
function extract_components(xi::AbstractVector, model::ODEModel)
    m = length(model.Ψ)
    x = xi[1:m]
    T = eltype(x)
    if length(xi) == m + 2
        return x, T(xi[m+1]), T(xi[m+2])
    elseif length(xi) == m + 1
        if model.keep_cx && !model.keep_cz
            return x, T(xi[m+1]), zero(T)
        elseif !model.keep_cx && model.keep_cz
            return x, zero(T), T(xi[m+1])
        else
            error("ambiguous xi length for phase constraints")
        end
    elseif length(xi) == m
        return x, zero(T), zero(T)
    else
        error("xi has invalid length")
    end
end

"""
    state_to_xi(model, state)

Return the vector xi = [x; (cx); (cz)] used in traveling-wave searches.
"""
function state_to_xi(model::ODEModel, state::ODEState)
    x = state.x
    if model.keep_cx && model.keep_cz
        return [x; state.cx === nothing ? 0.0 : state.cx; state.cz === nothing ? 0.0 : state.cz]
    elseif model.keep_cx && !model.keep_cz
        return [x; state.cx === nothing ? 0.0 : state.cx]
    elseif !model.keep_cx && model.keep_cz
        return [x; state.cz === nothing ? 0.0 : state.cz]
    else
        return x
    end
end

"""
    xi_to_state(model, xi)

Return the ODEState for xi = [x; (cx); (cz)]. Inverse of `state_to_xi`.
"""
function xi_to_state(model::ODEModel, xi::AbstractVector)
    x, cx, cz = extract_components(xi, model)
    if model.keep_cx || model.keep_cz
        return ODEState(x, cx, cz)
    else
        return ODEState(x)
    end
end

"""
    save_state(state, filename; header=true)

Save x to a text file, one coefficient per line, after a comment line with cx and cz.
"""
function save_state(state::ODEState, filename::String; header::Bool=true)
    open(filename, "w") do io
        if header
            cx = state.cx === nothing ? "none" : string(state.cx)
            cz = state.cz === nothing ? "none" : string(state.cz)
            println(io, "% cx=$(cx) cz=$(cz)")
        end
        for v in state.x
            println(io, v)
        end
    end
end

"""
    residual(model, x, cx, cz, R)

Return cx Cx x + cz Cz x - A1 x - (1/R) A2 x - N(x), which is zero for a traveling wave x.
"""
function residual(model::ODEModel, x::AbstractVector, cx::Real, cz::Real, R::Real)
    model.Cx === nothing && error("model has no TW operators (Cx)")
    model.Cz === nothing && error("model has no TW operators (Cz)")
    return (cx*model.Cx + cz*model.Cz)*x - model.A1*x - (1/R)*model.A2*x - model.N(x)
end

"""
    jacobian(model, x, cx, cz, R)

Return the derivative of `residual` with respect to x.
"""
function jacobian(model::ODEModel, x::AbstractVector, cx::Real, cz::Real, R::Real)
    model.Cx === nothing && error("model has no TW operators (Cx)")
    model.Cz === nothing && error("model has no TW operators (Cz)")
    return cx*model.Cx + cz*model.Cz - model.A1 - (1/R)*model.A2 - derivative(model.N, x)
end

"""
    save_sigma(model, cx, cz, T, filename)

Save the drift of a traveling wave over time T as a symmetry file for Channelflow. A wave speed that
the model does not solve for is saved as zero.
"""
function save_sigma(model::ODEModel, cx::Real, cz::Real, T::Real, filename::String)
    cx = model.keep_cx ? cx : zero(cx)
    cz = model.keep_cz ? cz : zero(cz)
    open(filename, "w") do file
        az = cz ≈ 0 ? 0 : round(-cz * T, sigdigits=6)
        ax = cx ≈ 0 ? 0 : round(-cx * T, sigdigits=6)
        write(file, "% 1\n1 1 1 1 $(ax) $(az)\n\n")
    end
end
