"""
    nested_embedding(source::ODEModel, target::ODEModel)

Exact coefficient embedding between nested CloudAtlas bases at identical
geometry. Account for each basis function's normalization; this is not a
projection from a larger space into a smaller one.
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

Cache the physical metric and factorizations for the B-orthogonal projector
`V * (V'B*V)⁻¹ * V'B`. Require a positive-definite metric and independent columns
of V. No regularization or explicit inverse is used.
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

"""B-orthogonal projection coefficients, for a state or columns of states."""
project_coefficients(p::MetricProjection, X::AbstractVecOrMat) =
    p.gram_factor \ (p.V' * (p.B * X))

"""B-orthogonal projection, returned in the original reference coordinates."""
project_state(p::MetricProjection, X::AbstractVecOrMat) = p.V * project_coefficients(p, X)

"""
    periodic_time_derivative(X, T)

Differentiate the trigonometric interpolant through columns `X[:,j]` at physical
times `(j-1)T/n`. The duplicated endpoint must be excluded. This independent
loop derivative does not evaluate an ODE. The even-grid Nyquist derivative is
zero at the sample nodes. Uses an O(n²) differentiation matrix for modest loops.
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

Measure a laboratory-frame loop in reference coordinates using independently
computed physical-time derivatives and reference vector-field values. Return
sample norms and weighted RMS/max summaries of reconstruction, `dXdt-F`, its
B-orthogonal components, and unresolved forcing. `reference` is the comparison
loop on the same phase grid. Positive state/rate scales must be declared and
held fixed across comparisons; the function never rescales by the trial period.
RPOs require the caller to supply consistent drift terms in F and dXdt.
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
