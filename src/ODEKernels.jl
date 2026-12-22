# In-place evaluation of f(x,R) and of Df(x,R)*v, without forming matrices

"""
    ODEWorkspace(model, [T=eltype(model.B)])

Work vector for `rhs!` and `jvp!`. Use a separate one for each thread.
"""
struct ODEWorkspace{T}
    weak::Vector{T}
end

ODEWorkspace(model::ODEModel, ::Type{T} = eltype(model.B)) where T =
    ODEWorkspace(zeros(T, length(model)))

function _check_workspace(out, x, workspace, m)
    length(out) == length(x) == length(workspace.weak) == m ||
        throw(DimensionMismatch("ODE kernel vector lengths"))
    (Base.mightalias(workspace.weak, out) || Base.mightalias(workspace.weak, x)) &&
        throw(ArgumentError("ODE workspace must not overlap inputs or output"))
    return nothing
end

# out = B⁻¹(weak + A1*v + A2*v/Re). Bfact is untyped in ODEModel, so pass the fields as arguments.
function _linear_mass_solve!(out, weak, A1, A2, Bfact, v, Re)
    mul!(weak, A1, v, one(Re), one(Re))
    mul!(weak, A2, v, inv(Re), one(Re))
    copyto!(out, weak)
    ldiv!(Bfact, out)
    return out
end

"""
    CloudAtlas.rhs!(out, model, x, Re, workspace)

Overwrite out with f(x,Re) = B⁻¹(A1*x + A2*x/Re + N(x)). Not exported, since scripts often define
their own rhs!.
"""
function rhs!(out::AbstractVector, model::ODEModel, x::AbstractVector, Re::Real, workspace::ODEWorkspace)
    _check_workspace(out, x, workspace, length(model))
    bilinear!(workspace.weak, model.N, x, x)
    _linear_mass_solve!(out, workspace.weak, model.A1, model.A2, model.Bfact, x, Re)
    return out
end

"""
    jvp!(out, model, x, v, Re, workspace)

Overwrite out with Df(x,Re)*v = B⁻¹(A1*v + A2*v/Re + N(v,x) + N(x,v)).
"""
function jvp!(out::AbstractVector, model::ODEModel, x::AbstractVector, v::AbstractVector, Re::Real, workspace::ODEWorkspace)
    _check_workspace(out, x, workspace, length(model))
    _check_workspace(out, v, workspace, length(model))
    weak = workspace.weak
    fill!(weak, zero(eltype(weak)))
    N = model.N
    for r in eachindex(N.val)
        i, j, k = N.ijk[r, 1], N.ijk[r, 2], N.ijk[r, 3]
        weak[i] += N.val[r] * (v[j] * x[k] + x[j] * v[k])
    end
    _linear_mass_solve!(out, weak, model.A1, model.A2, model.Bfact, v, Re)
    return out
end
