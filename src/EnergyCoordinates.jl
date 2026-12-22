# The ODE model in coordinates where the energy is the ordinary norm

"""
    EnergyCoordinates(B)
    EnergyCoordinates(model::ODEModel)

Coordinates q = C*x, where B = C'C is the Cholesky factorization of the inner-product matrix. The
kinetic energy is dot(q,q)/2.
"""
struct EnergyCoordinates{TC}
    C::TC
end

function EnergyCoordinates(B::AbstractMatrix)
    ishermitian(B) || throw(ArgumentError("energy coordinates require a symmetric Gram matrix"))
    C = cholesky(Hermitian(Matrix(B))).U
    return EnergyCoordinates{typeof(C)}(C)
end

EnergyCoordinates(model::ODEModel) = EnergyCoordinates(model.B)

"""
    to_energy(coordinates, x)

Return q = C*x.
"""
to_energy(coordinates::EnergyCoordinates, x::AbstractVecOrMat) = coordinates.C * x

"""
    from_energy(coordinates, q)

Return x = C⁻¹*q.
"""
from_energy(coordinates::EnergyCoordinates, q::AbstractVecOrMat) = coordinates.C \ q

"""
    EnergyWorkspace(model, [T=eltype(model.B)])

Work vectors for `energy_rhs!` and `energy_jvp!`. Use a separate one for each thread.
"""
struct EnergyWorkspace{T}
    x::Vector{T}
    v::Vector{T}
    result::Vector{T}
    ode::ODEWorkspace{T}
end

EnergyWorkspace(model::ODEModel, ::Type{T} = eltype(model.B)) where T =
    EnergyWorkspace(zeros(T, length(model)), zeros(T, length(model)),
                    zeros(T, length(model)), ODEWorkspace(model, T))

"""
    energy_rhs!(out, model, q, Re, coordinates, workspace)

Overwrite out with dq/dt = C f(C⁻¹q, Re).
"""
function energy_rhs!(out, model::ODEModel, q, Re, coordinates::EnergyCoordinates, workspace::EnergyWorkspace)
    _check_workspace(out, q, workspace.ode, length(model))
    copyto!(workspace.x, q)
    ldiv!(coordinates.C, workspace.x)
    rhs!(workspace.result, model, workspace.x, Re, workspace.ode)
    mul!(out, coordinates.C, workspace.result)
    return out
end

"""
    energy_jvp!(out, model, q, v, Re, coordinates, workspace)

Overwrite out with C Df(C⁻¹q, Re) C⁻¹v.
"""
function energy_jvp!(out, model::ODEModel, q, v, Re, coordinates::EnergyCoordinates, workspace::EnergyWorkspace)
    _check_workspace(out, q, workspace.ode, length(model))
    _check_workspace(out, v, workspace.ode, length(model))
    copyto!(workspace.x, q)
    copyto!(workspace.v, v)
    ldiv!(coordinates.C, workspace.x)
    ldiv!(coordinates.C, workspace.v)
    jvp!(workspace.result, model, workspace.x, workspace.v, Re, workspace.ode)
    mul!(out, coordinates.C, workspace.result)
    return out
end
