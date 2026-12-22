# Fast evaluation of the quadratic term, and models that are cheap to re-evaluate at new (α, γ).
#
# For a fixed (J, K, L, H), the unnormalized B, A1, A2 and N are exact polynomials in (α, γ),
# so a few sampled models determine the operators at every box size.

"""
    FastQuadratic(N::SparseBilinear; tol=1e-15)

Symmetrized form of `N`, sorted and grouped by input pair `(j, k)` with `j ≤ k`, for fast
evaluation of `N(x, x)` and its Jacobian. Use `quadratic!` and `add_quadratic_jacobian!`.
Keep `SparseBilinear` where ordered interactions matter, as in transfer diagnostics.
"""
struct FastQuadratic{T}
    pairptr::Vector{Int32}
    pairj::Vector{Int32}
    pairk::Vector{Int32}
    out::Vector{Int32}
    val::Vector{T}
    m::Int
end

function _symmetrized_entries(N::SparseBilinear{T}) where T
    entries = Dict{NTuple{3,Int32},T}()
    for r in eachindex(N.val)
        j, k = minmax(N.ijk[r, 2], N.ijk[r, 3])
        key = (Int32(j), Int32(k), Int32(N.ijk[r, 1]))
        entries[key] = get(entries, key, zero(T)) + N.val[r]
    end
    return entries
end

function _fast_quadratic(keys::Vector{NTuple{3,Int32}}, val::Vector{T}, m::Int) where T
    perm = sortperm(keys)
    keys, val = keys[perm], val[perm]
    pairptr, pairj, pairk = Int32[], Int32[], Int32[]
    for (r, key) in enumerate(keys)
        if r == 1 || key[1] != keys[r-1][1] || key[2] != keys[r-1][2]
            push!(pairptr, Int32(r))
            push!(pairj, key[1])
            push!(pairk, key[2])
        end
    end
    push!(pairptr, Int32(length(keys) + 1))
    return FastQuadratic(pairptr, pairj, pairk, [key[3] for key in keys], val, m)
end

function FastQuadratic(N::SparseBilinear{T}; tol::Real = 1e-15) where T
    entries = _symmetrized_entries(N)
    keys = [key for (key, value) in entries if abs(value) > tol]
    return _fast_quadratic(keys, [entries[key] for key in keys], N.m)
end

"""
    quadratic!(out, Q::FastQuadratic, x)

Overwrite `out` with `N(x, x)`. `out` must not overlap `x`.
"""
function quadratic!(out::AbstractVector, Q::FastQuadratic, x::AbstractVector)
    length(out) == length(x) == Q.m || throw(DimensionMismatch("quadratic vector lengths"))
    fill!(out, zero(eltype(out)))
    pairptr, target, val = Q.pairptr, Q.out, Q.val
    @inbounds for p in eachindex(Q.pairj)
        w = x[Q.pairj[p]] * x[Q.pairk[p]]
        @simd for r in pairptr[p]:(pairptr[p+1]-1)
            out[target[r]] += val[r] * w
        end
    end
    return out
end

"""
    add_quadratic_jacobian!(M, Q::FastQuadratic, x)

Add the derivative of `N(x, x)` with respect to `x` to the dense matrix `M`.
"""
function add_quadratic_jacobian!(M::AbstractMatrix, Q::FastQuadratic, x::AbstractVector)
    pairptr, target, val = Q.pairptr, Q.out, Q.val
    @inbounds for p in eachindex(Q.pairj)
        j, k = Q.pairj[p], Q.pairk[p]
        xj, xk = x[j], x[k]
        for r in pairptr[p]:(pairptr[p+1]-1)
            i = target[r]
            M[i, j] += val[r] * xk
            M[i, k] += val[r] * xj
        end
    end
    return M
end

"""
    GeometryOperators(model::ODEModel)

Operators of F(x, ρ) = (A1 + ρ A2) x + N(x, x), ρ = 1/Re, at one box size. Its zeros are the equilibria
of the model. Used by `newton_equilibrium`, `locate_fold` and `fold_solve`.
"""
struct GeometryOperators{T}
    α::T
    γ::T
    B::Matrix{T}
    A1::Matrix{T}
    A2::Matrix{T}
    N::FastQuadratic{T}
    Ψshear::Vector{T}
end

GeometryOperators(model::ODEModel) =
    GeometryOperators(model.α, model.γ, model.B, model.A1, model.A2, FastQuadratic(model.N), model.Ψshear)

# Entries of a dense or sparse quantity as a sparse (entries × monomials) coefficient matrix.
struct PolynomialEntries{T}
    index::Vector{Int}
    coeffs::SparseMatrixCSC{T,Int}
end

evaluate(p::PolynomialEntries, w::AbstractVector) = p.coeffs * w

"""
    GeometryFamily(J, K, L, H; degree=4, αrange=(0.4, 1.4), γrange=(0.6, 3.2), batch=nthreads())

Fit the exact polynomial dependence of the unnormalized operators on (α, γ) from a tensor
grid of `degree + 2` sampled models per axis. The extra sample per axis makes `fit_residual`
a real check that the fit is exact. Call `family(α, γ; normalize=true)` for the operators
at any box size. Models are built `batch` at a time; lower it to save memory at high truncation.
"""
struct GeometryFamily{T}
    J::Int
    K::Int
    L::Int
    H::Vector{Symmetry}
    ijkl::Matrix{Int}
    Ψshear::Vector{T}
    powers::Vector{NTuple{2,Int}}
    B::PolynomialEntries{T}
    A1::PolynomialEntries{T}
    A2::PolynomialEntries{T}
    Nkeys::Vector{NTuple{3,Int32}}
    N::PolynomialEntries{T}
    fit_residual::T
end

_monomials(α, γ, powers) = [α^p * γ^q for (p, q) in powers]

function _polynomial_fit(samples::AbstractMatrix{T}, X::Matrix{T}, index::Vector{Int}, droptol::Real;
                         chunk::Int = 1 << 16) where T
    size(X, 2) <= 64 || throw(ArgumentError("polynomial degree too high for support masks"))
    scale = vec(maximum(abs, X; dims = 1))
    I, J, V = Int[], Int[], T[]
    misfit = zero(T)
    # Columns are independent, so fit them a chunk at a time to bound the dense temporaries.
    for block in Iterators.partition(axes(samples, 2), chunk)
        S = samples[:, block]
        full = X \ S
        # Each entry has few monomials. Find them, then refit on just those columns, since the
        # full monomial system is too ill-conditioned to give coefficients to roundoff.
        terms = abs.(full) .* scale
        groups = Dict{UInt64,Vector{Int}}()
        for e in axes(full, 2)
            cutoff = droptol * maximum(@view terms[:, e])
            mask = foldl((bits, q) -> terms[q, e] > cutoff ? bits | (UInt64(1) << (q - 1)) : bits,
                         axes(full, 1); init = UInt64(0))
            push!(get!(groups, mask, Int[]), e)
        end
        fitted = zero(full)
        for (mask, entries) in groups
            columns = [q for q in axes(full, 1) if mask >> (q - 1) & 1 == 1]
            isempty(columns) && continue
            refit = X[:, columns] \ S[:, entries]
            for (position, e) in enumerate(entries), (row, q) in enumerate(columns)
                push!(I, block[e])
                push!(J, q)
                push!(V, refit[row, position])
                fitted[q, e] = refit[row, position]
            end
        end
        misfit += sum(abs2, X * fitted - S)
    end
    C = sparse(I, J, V, size(samples, 2), size(X, 2))
    residual = sqrt(misfit) / max(norm(samples), eps(T))
    return PolynomialEntries(index, C), residual
end

function _sample_matrix(matrices::Vector{<:AbstractMatrix{T}}) where T
    index = findall(i -> any(M -> M[i] != 0, matrices), eachindex(matrices[1]))
    return index, T[M[i] for M in matrices, i in index]
end

function GeometryFamily(J::Int, K::Int, L::Int, H::Vector{Symmetry};
                        degree::Int = 4, αrange = (0.4, 1.4), γrange = (0.6, 3.2),
                        droptol::Real = 1e-8, batch::Int = Threads.nthreads())
    n = degree + 2
    nodes(lo, hi) = [(lo + hi) / 2 + (hi - lo) / 2 * cos(π * (2i - 1) / (2n)) for i in 1:n]
    grid = vec([(α, γ) for α in nodes(αrange...), γ in nodes(γrange...)])
    T = Float64
    # Models are large at high truncation, so build `batch` at a time and keep only the
    # sampled operator entries.
    linear = Vector{NTuple{3,Matrix{T}}}(undef, length(grid))
    Nindex = Dict{NTuple{3,Int32},Int}()
    Nvalues = Vector{Vector{T}}(undef, length(grid))
    ijkl, Ψshear = nothing, nothing
    for qs in Iterators.partition(eachindex(grid), batch)
        built = Vector{Any}(undef, length(qs))
        redirect_stdout(devnull) do
            Threads.@threads for i in eachindex(qs)
                M = ODEModel(grid[qs[i]]..., J, K, L, H; normalize = false)
                built[i] = (; M.ijkl, M.Ψshear, linear = (Matrix{T}(M.B), Matrix{T}(M.A1), Matrix{T}(M.A2)),
                            N = _symmetrized_entries(M.N))
            end
        end
        for (i, q) in enumerate(qs)
            M = built[i]
            if ijkl === nothing
                ijkl, Ψshear = M.ijkl, M.Ψshear
            elseif M.ijkl != ijkl || M.Ψshear != Ψshear
                error("basis indices or wall-shear coefficients depend on geometry")
            end
            linear[q] = M.linear
            for key in keys(M.N)
                get!(Nindex, key, length(Nindex) + 1)
            end
            values = zeros(T, length(Nindex))
            for (key, value) in M.N
                values[Nindex[key]] = value
            end
            Nvalues[q] = values
            built[i] = nothing
        end
    end

    powers = vec([(p, q) for p in 0:degree, q in 0:degree])
    X = reduce(vcat, [_monomials(α, γ, powers)' for (α, γ) in grid])
    worst = zero(T)
    fit(k) = begin
        index, samples = _sample_matrix([l[k] for l in linear])
        fitted, residual = _polynomial_fit(samples, X, index, droptol)
        worst = max(worst, residual)
        fitted
    end
    B, A1, A2 = fit(1), fit(2), fit(3)

    Nkeys = sort!(collect(keys(Nindex)))
    samples = zeros(T, length(grid), length(Nkeys))
    for q in eachindex(grid)
        values = Nvalues[q]
        for (e, key) in enumerate(Nkeys)
            k = Nindex[key]
            k <= length(values) && (samples[q, e] = values[k])
        end
        Nvalues[q] = T[]
    end
    N, residual = _polynomial_fit(samples, X, collect(eachindex(Nkeys)), droptol)
    worst = max(worst, residual)
    return GeometryFamily(J, K, L, H, ijkl, Ψshear, powers, B, A1, A2, Nkeys, N, worst)
end

function _dense(p::PolynomialEntries{T}, w, m) where T
    M = zeros(T, m, m)
    M[p.index] = evaluate(p, w)
    return M
end

# Dense operators at (α, γ), the monomials w, and with `normalize` the scale s = sqrt.(diag(B)).
function _linear_operators(family::GeometryFamily{T}, α, γ, normalize) where T
    m = size(family.ijkl, 1)
    w = _monomials(T(α), T(γ), family.powers)
    B, A1, A2 = _dense(family.B, w, m), _dense(family.A1, w, m), _dense(family.A2, w, m)
    Ψshear = copy(family.Ψshear)
    s = normalize ? sqrt.(diag(B)) : nothing
    if normalize
        scale = s * s'
        B ./= scale
        A1 ./= scale
        A2 ./= scale
        Ψshear ./= s
    end
    return B, A1, A2, Ψshear, w, s
end

function (family::GeometryFamily{T})(α::Real, γ::Real; normalize::Bool = true, tol::Real = 1e-15) where T
    m = size(family.ijkl, 1)
    B, A1, A2, Ψshear, w, s = _linear_operators(family, α, γ, normalize)
    val = evaluate(family.N, w)
    if normalize
        for (e, (j, k, i)) in enumerate(family.Nkeys)
            val[e] /= s[i] * s[j] * s[k]
        end
    end
    keep = abs.(val) .> tol
    return GeometryOperators(T(α), T(γ), B, A1, A2, _fast_quadratic(family.Nkeys[keep], val[keep], m), Ψshear)
end

"""
    FamilyEvaluator(family)

Faster repeated evaluation of `family(α, γ)`. The quadratic term's sparsity pattern does not
depend on (α, γ), so it is grouped once here and each call only fills in values. `ev(α, γ)`
matches `family(α, γ)` except that it keeps entries that happen to vanish at that box.
"""
struct FamilyEvaluator{T}
    family::GeometryFamily{T}
    pattern::FastQuadratic{T}
    Nterms::SparseMatrixCSC{T,Int}      # monomials × entries, so each entry's terms are contiguous
end

function FamilyEvaluator(family::GeometryFamily{T}) where T
    # Nkeys is sorted, so _fast_quadratic keeps entries in Nkeys order.
    issorted(family.Nkeys) || error("family.Nkeys must be sorted")
    pattern = _fast_quadratic(family.Nkeys, zeros(T, length(family.Nkeys)), size(family.ijkl, 1))
    return FamilyEvaluator(family, pattern, sparse(transpose(family.N.coeffs)))
end

function (ev::FamilyEvaluator{T})(α::Real, γ::Real; normalize::Bool = true) where T
    Q, C = ev.pattern, ev.Nterms
    B, A1, A2, Ψshear, w, s = _linear_operators(ev.family, α, γ, normalize)
    inv_s = normalize ? inv.(s) : ones(T, Q.m)
    val = Base.similar(Q.val)
    rows, coeffs = rowvals(C), nonzeros(C)
    @inbounds for p in eachindex(Q.pairj)
        sjk = inv_s[Q.pairj[p]] * inv_s[Q.pairk[p]]
        for r in Q.pairptr[p]:(Q.pairptr[p+1]-1)
            acc = zero(T)
            for n in nzrange(C, r)
                acc += coeffs[n] * w[rows[n]]
            end
            val[r] = acc * sjk * inv_s[Q.out[r]]
        end
    end
    N = FastQuadratic(Q.pairptr, Q.pairj, Q.pairk, Q.out, val, Q.m)
    return GeometryOperators(T(α), T(γ), B, A1, A2, N, Ψshear)
end

"""
    equilibrium_residual(ops, x, ρ)

Return F(x, ρ), which is zero for an equilibrium x at Re = 1/ρ.
"""
function equilibrium_residual(ops::GeometryOperators, x::AbstractVector, ρ::Real)
    return quadratic!(Base.similar(x), ops.N, x) + ops.A1 * x + ρ * (ops.A2 * x)
end

"""
    equilibrium_jacobian(ops, x, ρ)

Return the derivative of `equilibrium_residual` with respect to x.
"""
function equilibrium_jacobian(ops::GeometryOperators, x::AbstractVector, ρ::Real)
    return add_quadratic_jacobian!(ops.A1 + ρ * ops.A2, ops.N, x)
end

shear(x::AbstractVector, ops::GeometryOperators) = one(eltype(x)) + dot(x, ops.Ψshear)

"""
    newton_equilibrium(ops, x, ρ; tol=1e-11, maxiter=15)

Newton's method for `F(x, ρ) = 0`. Returns `(x, converged)`.
"""
function newton_equilibrium(ops::GeometryOperators, x0::AbstractVector, ρ::Real;
                            tol::Real = 1e-11, maxiter::Int = 15)
    x = copy(x0)
    for _ in 1:maxiter
        r = equilibrium_residual(ops, x, ρ)
        norm(r) <= tol * max(norm(x), eps()) && return x, true
        x -= equilibrium_jacobian(ops, x, ρ) \ r
        all(isfinite, x) || break
    end
    return x, false
end

"""
    locate_fold(ops, x, Re; dRe=-5.0, minstep=0.05, maxchange=0.2)

Find the critical Reynolds number of an equilibrium x at Re, i.e. the saddle-node bifurcation (fold)
where it appears. Follow it down in Re by natural continuation until the steps fail, then refine with
`fold_solve`. Returns the `fold_solve` result.
"""
function locate_fold(ops::GeometryOperators, x0::AbstractVector, Re::Real;
                     dRe::Real = -5.0, minstep::Real = 0.05, maxchange::Real = 0.2)
    x, Re = copy(x0), float(Re)
    while abs(dRe) > minstep
        trial, converged = newton_equilibrium(ops, x, 1 / (Re + dRe))
        if converged && norm(trial - x) <= maxchange * norm(x)
            x, Re = trial, Re + dRe
        else
            dRe /= 2
        end
    end
    v = svd(equilibrium_jacobian(ops, x, 1 / Re)).V[:, end]
    return fold_solve(ops, x, v, 1 / Re)
end

"""
    fold_solve(ops, x, v, ρ; tol=1e-10, maxiter=25)

Solve the Moore-Spence system for a saddle-node of equilibria in ρ = 1/Re:
`F(x, ρ) = 0`, `DF(x, ρ) v = 0`, `c'v = 1`, with `c` the initial null vector.
Returns `(x, v, ρ, converged, iterations)`.
"""
function fold_solve(ops::GeometryOperators, x0::AbstractVector, v0::AbstractVector, ρ0::Real;
                    tol::Real = 1e-10, maxiter::Int = 25)
    m = length(x0)
    x, ρ = copy(x0), float(ρ0)
    v = v0 / norm(v0)
    c = copy(v)
    for iteration in 1:maxiter
        F = equilibrium_residual(ops, x, ρ)
        J = equilibrium_jacobian(ops, x, ρ)
        residual = [F; J * v; dot(c, v) - 1]
        if norm(residual) <= tol * max(norm(x), eps())
            return (; x, v, ρ, converged = true, iterations = iteration - 1)
        end
        Hv = add_quadratic_jacobian!(zeros(m, m), ops.N, v)
        Z = zeros(2m + 1, 2m + 1)
        Z[1:m, 1:m] = J
        Z[m+1:2m, 1:m] = Hv
        Z[m+1:2m, m+1:2m] = J
        Z[1:m, end] = ops.A2 * x
        Z[m+1:2m, end] = ops.A2 * v
        Z[end, m+1:2m] = c
        step = Z \ residual
        x -= step[1:m]
        v -= step[m+1:2m]
        ρ -= step[end]
        all(isfinite, step) || break
    end
    return (; x, v, ρ, converged = false, iterations = maxiter)
end
