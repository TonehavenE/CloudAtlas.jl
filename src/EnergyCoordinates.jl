"""
    EnergyCoordinates(B)
    EnergyCoordinates(model::ODEModel)

Factor the symmetric positive-definite Gram matrix as `B = C'C`. The energy
coordinates `q = C*x` have energy `dot(q,q)/2`. No regularization or transformed
quadratic tensor is used. Inspect `cond(B)` before interpreting conditioning gains.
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

"""Map coefficients to energy coordinates, allocating the result."""
to_energy(coordinates::EnergyCoordinates, x::AbstractVecOrMat) = coordinates.C * x

"""Map energy coordinates to coefficients using a triangular solve."""
from_energy(coordinates::EnergyCoordinates, q::AbstractVecOrMat) = coordinates.C \ q

"""Private scratch vectors for energy RHS/JVP evaluation; allocate one per task."""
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

Evaluate the conjugated vector field, retaining the sparse interactions and mass solve.
Output may alias input. Workspace vectors must remain private to the workspace.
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

Evaluate the conjugated derivative action without a dense Jacobian or inverse.
Output may alias either input. Workspace vectors must remain private.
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
