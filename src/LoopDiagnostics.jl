# Moving states between models of different size, and testing how well a smaller space holds a periodic orbit

"""
    nested_embedding(source::ODEModel, target::ODEModel)

Return the matrix E for which E*x are the coefficients in target of the velocity field with
coefficients x in source. target must have the same α, γ and contain all basis functions of source.
"""
function nested_embedding(source::ODEModel, target::ODEModel)
    (source.α == target.α && source.γ == target.γ) ||
        throw(ArgumentError("exact embedding requires identical geometry"))
    positions = _embedding_positions(source.ijkl, target.ijkl)
    scales = [innerproduct(target.Ψ[i], source.Ψ[j]) /
              innerproduct(target.Ψ[i], target.Ψ[i]) for (j, i) in enumerate(positions)]
    return sparse(positions, collect(1:length(source)), scales, length(target), length(source))
end

"""
    MetricProjection(B, V)

Orthogonal projection onto the columns of V in the inner product x'B*y. The columns must be linearly
independent. See `project_state` and `project_coefficients`.
"""
struct MetricProjection{TB,TV,TF,TG}
    B::TB
    V::TV
    metric_factor::TF
    gram_factor::TG
end

function MetricProjection(B::AbstractMatrix, V::AbstractMatrix)
    size(B, 1) == size(B, 2) == size(V, 1) || throw(DimensionMismatch("metric and basis"))
    ishermitian(B) || throw(ArgumentError("metric must be Hermitian"))
    metric, basis = Matrix(B), Matrix(V)
    factor = cholesky(Hermitian(metric))
    gram = cholesky(Hermitian(basis' * metric * basis))
    return MetricProjection(metric, basis, factor, gram)
end

"""
    project_coefficients(p::MetricProjection, X)

Return the c for which V*c is the projection of the state X, or of each column of X.
"""
project_coefficients(p::MetricProjection, X::AbstractVecOrMat) =
    p.gram_factor \ (p.V' * (p.B * X))

"""
    project_state(p::MetricProjection, X)

Return the projection V*c of the state X, or of each column of X.
"""
project_state(p::MetricProjection, X::AbstractVecOrMat) = p.V * project_coefficients(p, X)

"""
    periodic_time_derivative(X, T)

Return the time derivative of a function of period T from its values X[:,j] at times (j-1)T/n,
j = 1:n, by trigonometric interpolation. Do not include the repeated end point.
"""
function periodic_time_derivative(X::AbstractMatrix, T::Real)
    isfinite(T) && T > 0 || throw(ArgumentError("period must be finite and positive"))
    n = size(X, 2)
    n >= 3 || throw(ArgumentError("at least three distinct periodic samples are required"))
    D = zeros(promote_type(eltype(X), typeof(float(T))), n, n)
    for j in 1:n, k in 1:n
        j == k && continue
        d = j - k
        D[j, k] = (π / T) * (isodd(d) ? -1 : 1) *
                  (iseven(n) ? cospi(d / n) / sinpi(d / n) : inv(sinpi(d / n)))
    end
    return (X .- sum(X; dims=2) / n) * transpose(D)
end

"""
    loop_defect_diagnostics(projection, X, dXdt, F; reference=X,
                            state_scale, rate_scale, weights)

Measure how nearly a closed loop X[:,j] is a periodic orbit, given its time derivatives dXdt and the
values F of the vector field at the same points. The defect dXdt - F is zero for a periodic orbit.
Return series, the norms at each point of the loop, and summary, their weighted rms and maximum, also
relative to state_scale and rate_scale:

  reconstruction        X - reference
  defect                dXdt - F
  retained_defect       the part of the defect in the space of projection
  complementary_defect  the rest of the defect
  unresolved_forcing    the part of F outside that space
  weak_dual             B*(dXdt - F), in the dual norm

For a relative periodic orbit, include the drift terms in both F and dXdt.
"""
function loop_defect_diagnostics(p::MetricProjection, X::AbstractMatrix,
                                 dXdt::AbstractMatrix, F::AbstractMatrix;
                                 reference=X, state_scale::Real, rate_scale::Real,
                                 weights=ones(size(X, 2)))
    size(X) == size(dXdt) == size(F) == size(reference) ||
        throw(DimensionMismatch("loop, derivative, vector field, and reference"))
    size(X, 1) == size(p.B, 1) || throw(DimensionMismatch("loop and metric"))
    n = size(X, 2)
    length(weights) == n && n > 0 || throw(DimensionMismatch("sample weights"))
    all(w -> isfinite(w) && w >= 0, weights) && sum(weights) > 0 ||
        throw(ArgumentError("weights must be finite, nonnegative, and have positive sum"))
    all(s -> isfinite(s) && s > 0, (state_scale, rate_scale)) ||
        throw(ArgumentError("fixed state and rate scales must be finite and positive"))
    all(A -> all(isfinite, A), (X, dXdt, F, reference)) ||
        throw(ArgumentError("loop data must be finite"))
    w = weights / sum(weights)
    column_norms(A) = sqrt.(max.(real.(vec(sum(conj.(A) .* (p.B * A); dims=1))), 0))
    defect = dXdt - F
    retained = project_state(p, defect)
    weak = p.B * defect
    weak_norms = sqrt.(max.(real.(vec(sum(conj.(weak) .* (p.metric_factor \ weak); dims=1))), 0))
    series = (; reconstruction=column_norms(X - reference), defect=column_norms(defect),
              retained_defect=column_norms(retained),
              complementary_defect=column_norms(defect - retained),
              unresolved_forcing=column_norms(F - project_state(p, F)), weak_dual=weak_norms)
    entries = Pair{Symbol,Float64}[]
    for (name, values) in pairs(series)
        rms, peak = sqrt(dot(w, values.^2)), maximum(values)
        scale = name == :reconstruction ? state_scale : rate_scale
        append!(entries, [Symbol(name, :_rms) => rms, Symbol(name, :_max) => peak,
                          Symbol(name, :_relative_rms) => rms / scale,
                          Symbol(name, :_relative_max) => peak / scale])
    end
    return (; summary=(; entries...), series)
end
