"""Return the weak Galerkin residual `A1*x + A2*x/Re + N(x,x)`."""
weak_residual(model::ODEModel, x::AbstractVector, Re::Real) =
    model.A1 * x + (model.A2 * x) / Re + model.N(x)

"""Return the Jacobian of [`weak_residual`](@ref) with respect to `x`."""
weak_jacobian(model::ODEModel, x::AbstractVector, Re::Real) =
    model.A1 + model.A2 / Re + derivative(model.N, x)

"""Physical velocity norm induced by a Galerkin mass matrix."""
physical_norm(B::AbstractMatrix, x::AbstractVector) =
    sqrt(max(real(dot(x, B * x)), zero(real(dot(x, B * x)))))
physical_norm(model::ODEModel, x::AbstractVector) = physical_norm(model.B, x)

"""Dual norm of a weak residual, `sqrt(r' * B^-1 * r)`."""
dual_norm(B::AbstractMatrix, r::AbstractVector) =
    sqrt(max(real(dot(r, B \ r)), zero(real(dot(r, B \ r)))))
dual_norm(model::ODEModel, r::AbstractVector) = dual_norm(model.B, r)

"""
    roll_streak_wave_labels(model)

Label every coefficient as `:roll`, `:streak`, or `:wave`. Streaks are the
streamwise velocity (`i=1`) in the `j=0` sector. Rolls are the remaining
cross-stream velocity forms in that sector. Every `j != 0` mode is a wave.
"""
function roll_streak_wave_labels(model::ODEModel)
    return [
        model.ijkl[n, 2] != 0 ? :wave :
        model.ijkl[n, 1] == 1 ? :streak : :roll
        for n in axes(model.ijkl, 1)
    ]
end

function _subspace_energy(B, x, indices)
    isempty(indices) && return zero(float(eltype(x)))
    return real(dot(x[indices], B[indices, indices] * x[indices])) / 2
end

"""
    roll_streak_wave_energies(model, x)

Return physical `B`-metric roll, streak, wave, and total perturbation energies.
The three subspaces are mutually `B`-orthogonal for the CloudAtlas basis. The
result includes `partition_defect`, which should be roundoff-sized.
"""
function roll_streak_wave_energies(model::ODEModel, x::AbstractVector)
    labels = roll_streak_wave_labels(model)
    roll = _subspace_energy(model.B, x, findall(==(:roll), labels))
    streak = _subspace_energy(model.B, x, findall(==(:streak), labels))
    wave = _subspace_energy(model.B, x, findall(==(:wave), labels))
    total = real(dot(x, model.B * x)) / 2
    return (; roll, streak, wave, total,
            partition_defect = roll + streak + wave - total)
end

"""Return physical energies grouped by horizontal Fourier magnitude `(|j|,|k|)`."""
function horizontal_energies(model::ODEModel, x::AbstractVector)
    groups = Dict{Tuple{Int,Int},Vector{Int}}()
    for n in eachindex(x)
        key = (abs(model.ijkl[n, 2]), abs(model.ijkl[n, 3]))
        push!(get!(groups, key, Int[]), n)
    end
    return Dict(key => _subspace_energy(model.B, x, indices) for (key, indices) in groups)
end

"""
    quadratic_form_contributions(B, x)

Coordinate contributions `x .* (B*x)` to `x'B*x`. They sum exactly but may be
negative when the basis is not orthogonal, so wall-normal aggregations made
from them are explicitly basis-dependent.
"""
quadratic_form_contributions(B::AbstractMatrix, x::AbstractVector) = x .* (B * x)

"""
    aggregate_nonlinear_transfers(model, x; labels=roll_streak_wave_labels(model))

Aggregate the exact kinetic-energy-rate terms
`x[i] * N[i,j,k] * x[j] * x[k]`. The key is
`(receiving_sector, input_sector_1, input_sector_2)`; input sectors are sorted
because both ordered tensor entries are already included in `model.N`.
"""
function aggregate_nonlinear_transfers(
    model::ODEModel,
    x::AbstractVector;
    labels = roll_streak_wave_labels(model),
)
    length(labels) == length(x) || error("one label is required per coefficient")
    transfers = Dict{Tuple{eltype(labels),eltype(labels),eltype(labels)},Float64}()
    for r in eachindex(model.N.val)
        i, j, k = model.N.ijk[r, :]
        a, b = labels[j] <= labels[k] ? (labels[j], labels[k]) : (labels[k], labels[j])
        key = (labels[i], a, b)
        value = Float64(x[i] * model.N.val[r] * x[j] * x[k])
        transfers[key] = get(transfers, key, 0.0) + value
    end
    return transfers
end

"""Cumulative fraction of absolute grouped transfer captured by largest groups."""
function cumulative_transfer_fraction(transfers::AbstractDict)
    magnitudes = sort!(abs.(collect(values(transfers))); rev = true)
    total = sum(magnitudes)
    isempty(magnitudes) && return Float64[]
    iszero(total) && return zeros(length(magnitudes))
    return cumsum(magnitudes) ./ total
end

_triad_allowed(qi, qj, qk) =
    abs(qi) == abs(qj) + abs(qk) || abs(qi) == abs(abs(qj) - abs(qk))

"""
    structural_identity_report(model)

Check the advective skew identity, horizontal Fourier selection rule, and
horizontal block preservation of the linear operators. Defects are evaluated
directly from the stored sparse tensor, without forming a dense cube.
"""
function structural_identity_report(model::ODEModel)
    entries = Dict(
        Tuple(model.N.ijk[r, :]) => model.N.val[r] for r in eachindex(model.N.val)
    )
    T = eltype(model.N.val)
    skew_defect = zero(T)
    fourier_violations = 0
    sx, sy, sz, tx, tz = halfbox_symmetries()
    symmetries = (; sx, sy, sz, tx, tz)
    symmetry_violations = Dict(name => 0 for name in keys(symmetries))
    for ((i, j, k), value) in entries
        skew_defect = max(skew_defect, abs(value + get(entries, (k, j, i), zero(T))))
        ji, ki = model.ijkl[i, 2], model.ijkl[i, 3]
        jj, kj = model.ijkl[j, 2], model.ijkl[j, 3]
        jk, kk = model.ijkl[k, 2], model.ijkl[k, 3]
        fourier_violations += !(_triad_allowed(ji, jj, jk) && _triad_allowed(ki, kj, kk))
        for (name, symmetry) in pairs(symmetries)
            sign_product = symmetry_sign(model.ijkl[i, :], symmetry) *
                           symmetry_sign(model.ijkl[j, :], symmetry) *
                           symmetry_sign(model.ijkl[k, :], symmetry)
            symmetry_violations[name] += sign_product != 1
        end
    end

    function linear_violations(A)
        count = 0
        for i in axes(A, 1), j in axes(A, 2)
            iszero(A[i, j]) && continue
            hi = abs.(model.ijkl[i, 2:3])
            hj = abs.(model.ijkl[j, 2:3])
            count += hi != hj
        end
        return count
    end

    return (;
        skew_defect,
        fourier_violations,
        symmetry_violations,
        A1_horizontal_block_violations = linear_violations(model.A1),
        A2_horizontal_block_violations = linear_violations(model.A2),
        B_horizontal_block_violations = linear_violations(model.B),
    )
end

function _embedding_positions(source_ijkl, target_ijkl)
    target = Dict(Tuple(target_ijkl[n, :]) => n for n in axes(target_ijkl, 1))
    positions = Int[]
    for n in axes(source_ijkl, 1)
        key = Tuple(source_ijkl[n, :])
        haskey(target, key) || error("target basis does not contain source mode $key")
        push!(positions, target[key])
    end
    return positions
end

function _metric_cosine(B, x, y)
    nx = physical_norm(B, x)
    ny = physical_norm(B, y)
    (iszero(nx) || iszero(ny)) && return NaN
    return real(dot(x, B * y)) / (nx * ny)
end

"""
    liftability_diagnostics(source_model, target_model, x, Re)

Zero-embed a source state in a nested raw-coordinate target basis and compute
the complementary forcing, unresolved block predictor, and full first Newton
correction. Residual norms use the physical dual norm. `JUU_condition_metric`
is formed after `B_UU` whitening; `JUU_spectrum` is the generalized dynamical
spectrum of `(J_UU,B_UU)`.
"""
function liftability_diagnostics(
    source_model::ODEModel,
    target_model::ODEModel,
    x::AbstractVector,
    Re::Real,
)
    retained = _embedding_positions(source_model.ijkl, target_model.ijkl)
    unresolved = setdiff(collect(1:length(target_model)), retained)
    embedded = zeros(promote_type(eltype(x), eltype(target_model.B)), length(target_model))
    embedded[retained] = x

    linear = target_model.A1 * embedded + (target_model.A2 * embedded) / Re
    nonlinear = target_model.N(embedded)
    residual = linear + nonlinear
    jacobian = weak_jacobian(target_model, embedded, Re)
    g = residual[unresolved]
    JUU = jacobian[unresolved, unresolved]
    BUU = target_model.B[unresolved, unresolved]

    predicted_unresolved = -(JUU \ g)
    predicted = zeros(eltype(predicted_unresolved), length(target_model))
    predicted[unresolved] = predicted_unresolved
    first_newton = -(jacobian \ residual)

    residual_norm = dual_norm(target_model, residual)
    balance_scale = dual_norm(target_model, linear) + dual_norm(target_model, nonlinear)
    predicted_residual = weak_residual(target_model, embedded + predicted, Re)
    newton_residual = weak_residual(target_model, embedded + first_newton, Re)

    L = Matrix(cholesky(Symmetric(Matrix(BUU))).L)
    JUU_metric = L \ (JUU / transpose(L))
    spectrum = eigvals(BUU \ JUU)

    return (;
        retained,
        unresolved,
        embedded,
        residual,
        riesz_residual = target_model.B \ residual,
        retained_weak_residual = norm(residual[retained]),
        unresolved_weak_residual = norm(g),
        leakage_norm = residual_norm,
        leakage_fraction = residual_norm / max(balance_scale, eps(Float64)),
        predicted_unresolved,
        predicted_correction_norm = physical_norm(BUU, predicted_unresolved),
        predicted_residual_norm = dual_norm(target_model, predicted_residual),
        predicted_reduction = dual_norm(target_model, predicted_residual) /
                              max(residual_norm, eps(Float64)),
        first_newton,
        first_newton_norm = physical_norm(target_model, first_newton),
        first_newton_unresolved_norm = physical_norm(BUU, first_newton[unresolved]),
        first_newton_residual_norm = dual_norm(target_model, newton_residual),
        first_newton_reduction = dual_norm(target_model, newton_residual) /
                                 max(residual_norm, eps(Float64)),
        predictor_newton_alignment =
            _metric_cosine(BUU, predicted_unresolved, first_newton[unresolved]),
        JUU_condition_raw = cond(JUU),
        JUU_condition_metric = cond(JUU_metric),
        JUU_spectrum = spectrum,
        JUU_spectral_abscissa = maximum(real, spectrum),
        JUU_min_abs_eigenvalue = minimum(abs, spectrum),
    )
end
