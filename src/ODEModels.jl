import Base.length


# """
# ODEModel
# """
# struct ODEModel{T, TB, TF, TDF} 
#     α::T                         # streamwise wavenumber α = 2pi/Lx
#     γ::T                         # spanwise wavenumber γ = 2pi/Lz
#     H::Vector{Symmetry}          # symmetry subgroup
#     ijkl::Matrix{Int}            # set of allowed i,j,k,l indices 
#     Ψ::Vector{BasisFunction{T}}  # basis set built from allowed i,j,k,l
#     #Ψshear::Vector{T}            # value of dΨudy at walls, used to calculate shear rate
#     B::AbstractMatrix{T}         # inner product matrix 
#     A1::AbstractMatrix{T}        # linear term arising from base flow
#     A2::AbstractMatrix{T}        # linear term arising from Laplacian
#     N::SparseBilinear{T}         # nonlinear term from u dot grad u
#     Bfact::TB                    # LU factorization of inner product matrix
#     f::TF                        # RHS function for ODE dx/dt = f(x,R) 
#     Df::TDF                      # Df(x,R), the derivative of f, [Df]_ij = df_i/dx_j
# end

"""
    ODEModel{T<:Real}

Galerkin projection of plane Couette flow onto the basis functions Ψ. The perturbation velocity is
u(x,t) = Σ x[n] Ψ[n], and its coefficients obey

    B dx/dt = A1 x + (1/R) A2 x + N(x)

or dx/dt = f(x,R), with Jacobian Df(x,R). length(model) is the dimension of x. A model built with
tw=true also has the fields for traveling waves with wave speeds cx, cz.
"""
struct ODEModel{T<:Real} 
    α::T                         # streamwise wavenumber α = 2pi/Lx
    γ::T                         # spanwise wavenumber γ = 2pi/Lz
    H::Vector{Symmetry}
    ijkl::Matrix{Int}
    Ψ::Vector{BasisFunction{T}}
    B::Matrix{T}
    A1::Matrix{T}
    A2::Matrix{T}
    N::SparseBilinear{T}
    Bfact
    f
    Df
    Ψshear::Vector{T}            # wall shear of each Ψ, used by shear(x, model)

    # Traveling-wave fields, set when the model is built with tw=true
    Cx::Union{Matrix{T}, Nothing}  # x-translation operator, <Ψi, ∂Ψj/∂x>
    Cz::Union{Matrix{T}, Nothing}  # z-translation operator, <Ψi, ∂Ψj/∂z>
    keep_cx::Bool                  # whether to enforce x-phase constraint
    keep_cz::Bool                  # whether to enforce z-phase constraint
    f_tw                           # RHS dx/dt = f(x, cx, cz, R)
    Df_tw                          # Jacobian of f_tw w.r.t. x
    g                              # TW residual factory g(xref)(xi, R) = 0
    Dg                             # TW bordered Jacobian factory
end

# Model of dx/dt = f(x,R) alone, without traveling-wave fields
ODEModel(α::T, γ::T, H, ijkl, Ψ, B, A1, A2, N, Bfact, f, Df) where {T<:Real} =
    ODEModel(α, γ, H, ijkl, Ψ, B, A1, A2, N, Bfact, f, Df, wall_shear(Ψ),
             nothing, nothing, false, false, nothing, nothing, nothing, nothing)

# Indices i of the basis functions with given (component, x-waveindex, z-waveindex)
function _quadratic_output_index(Ψ::AbstractVector{<:BasisFunction})
    index = Dict{NTuple{3,Int},Vector{Int}}()
    for (i, ψ) in pairs(Ψ), component in 1:3
        u = ψ.u[component]
        u.coeff == 0 && continue
        key = (component, u.ejx.waveindex, u.ekz.waveindex)
        push!(get!(() -> Int[], index, key), i)
    end
    return index
end

"""
    build_quadratic_operator(Ψ; tol=1e-15, show_progress=true)

Return the SparseBilinear N[i,j,k] = -<Ψi, Ψj dotgrad Ψk>. Computes inner products only for those i
whose Fourier modes appear in Ψj dotgrad Ψk; all others are zero.
"""
function build_quadratic_operator(
    Ψ::AbstractVector{BasisFunction{T}};
    tol::Real = 1e-15,
    show_progress::Bool = true,
) where T<:Real
    m = length(Ψ)
    output_index = _quadratic_output_index(Ψ)
    marks = zeros(Int, m)
    generation = 0
    candidates = Int[]
    I = Int[]
    J = Int[]
    K = Int[]
    values = T[]

    for j in 1:m
        show_progress && print("$j ")
        for k in 1:m
            Ψj_dotgrad_Ψk = dotgrad(Ψ[j], Ψ[k])
            generation += 1
            empty!(candidates)
            for component in 1:3, term in Ψj_dotgrad_Ψk[component]
                (term.coeff == 0 || term.ejx.coeff == 0 || term.ekz.coeff == 0) && continue
                key = (component, term.ejx.waveindex, term.ekz.waveindex)
                indexed = get(output_index, key, nothing)
                indexed === nothing && continue
                for i in indexed
                    if marks[i] != generation
                        marks[i] = generation
                        push!(candidates, i)
                    end
                end
            end
            sort!(candidates)
            for i in candidates
                value = -innerproduct(Ψ[i], Ψj_dotgrad_Ψk)
                if abs(value) > tol
                    push!(I, i)
                    push!(J, j)
                    push!(K, k)
                    push!(values, value)
                end
            end
        end
    end
    show_progress && println()
    return SparseBilinear(I, J, K, values, m)
end

# Number type for assembling the operators of an ODEModel{T}. The y integrals multiply out polynomials whose
# coefficients alternate in sign and grow fast with L, so Float64 models are assembled in double-double.
_assembly_type(::Type{T}) where {T<:Real} = T
_assembly_type(::Type{Float64}) = Float64x2

"""
    ODEModel(α, γ, J, K, L, H; normalize=false, orthogonalize=false, tw=false)

Build the model with Fourier wavenumbers α = 2π/Lx, γ = 2π/Lz from all basis functions with
|j| ≤ J, |k| ≤ K, l ≤ L that have the symmetries H. See `basisSet` for normalize and orthogonalize.
Set tw=true for traveling waves.
"""
function ODEModel(α::T, γ::T, J::Int, K::Int, L::Int, H::Vector{Symmetry};
                  normalize=false, orthogonalize=false, tw=false) where T<:Real
    ijkl = basisIndices(J,K,L,H)    # Compute set of allowed ijkl for H-symmetric Ψijkl
    m = size(ijkl,1)                # State space dimension
    println("J,K,L,m == $J,$K,$L,$m")
    println("(2J+1)(2K+1)(2L+1) + 1 == $((2J+1)*(2K+1)*(2L+1) + 1)")
    return ODEModel(α, γ, ijkl, H; normalize=normalize, orthogonalize=orthogonalize, tw=tw)
end

"""
    ODEModel(α, γ, ijkl, H; normalize=false, orthogonalize=false, tw=false)

Build the model from a chosen set of basis functions, one row i,j,k,l of ijkl for each, for example
some of the rows of basisIndices(J,K,L,H). All of them must have the symmetries H.
"""
function ODEModel(α::T, γ::T, ijkl::Matrix{Int}, H::Vector{Symmetry};
                  normalize=false, orthogonalize=false, tw=false) where T<:Real
    m = size(ijkl,1)                # State space dimension
    TA = _assembly_type(T)
    ΨA = basisSet(TA(α), TA(γ), ijkl, normalize=normalize, orthogonalize=orthogonalize)  # Construct basis set
    Ψ = BasisFunction{T}.(ΨA)

    println("Making matrices B,A ...")
    y = Polynomial{TA, :y}([zero(TA), one(TA)])

    #B   = [innerproduct(Ψ[i], Ψ[j]) for i in 1:m, j in 1:m]
    #A1a = [-innerproduct(Ψ[i], y*xderivative(Ψ[j])) for i in 1:m, j in 1:m]
    #A1b = [-innerproduct(Ψ[i], vex(Ψ[j])) for i in 1:m, j in 1:m]
    #A2  = [innerproduct(Ψ[i], laplacian(Ψ[j])) for i in 1:m, j in 1:m]
    #A1 = A1a + A1b
    B = zeros(T,m,m)
    A1 = zeros(T,m,m)
    A2 = zeros(T,m,m)
    
    for j in 1:m
        ydΨjdx = y*xderivative(ΨA[j])
        vexΨj = vex(ΨA[j])
        laplΨj = laplacian(ΨA[j])
        for i in 1:m
            B[i,j] = innerproduct(ΨA[i], ΨA[j])
            A1[i,j] = -(innerproduct(ΨA[i], ydΨjdx) + innerproduct(ΨA[i], vexΨj))
            A2[i,j] = innerproduct(ΨA[i], laplΨj)
        end
    end

    println("Making quadratic operator N...")
    N = SparseBilinear{T}(build_quadratic_operator(ΨA))

    # precompute LU decomp of Bf to speed repeated calls to Bf x = b solves
    Bfact = lu(B)
    
    # construct Re-parameterized f and Df functions 
    f(x,R)  = Bfact\(A1*x + (1/R)*(A2*x) + N(x))
    Df(x,R) = Bfact\(A1 + (1/R)*(A2) + derivative(N,x))

    model = ODEModel(α, γ, H, ijkl, Ψ, B, A1, A2, N, Bfact, f, Df)
    tw || return model

    println("Making matrices Cx,Cz...")
    Cx = T[innerproduct(ΨA[i], xderivative(ΨA[j])) for i in 1:m, j in 1:m]
    Cz = T[innerproduct(ΨA[i], zderivative(ΨA[j])) for i in 1:m, j in 1:m]

    keep_cx = !all(iszero, Cx)
    keep_cz = !all(iszero, Cz)

    println("Phase constraints: keep_cx = $keep_cx, keep_cz = $keep_cz")

    # ODE form for traveling wave: dx/dt = f_tw(x, cx, cz, R)
    function f_tw(x::AbstractVector, cx::Real, cz::Real, R::Real)
        return Bfact \ (A1*x + (1/R)*(A2*x) + cx*Cx*x + cz*Cz*x + N(x))
    end

    # Jacobian of f_tw with respect to x only
    function Df_tw(x::AbstractVector, cx::Real, cz::Real, R::Real)
        return Bfact \ (A1 + (1/R)*A2 + cx*Cx + cz*Cz + derivative(N, x))
    end

    g(xref) = g_tw_with_ref(model, xref)
    Dg(xref) = Dg_tw_with_ref(model, xref)
    model = ODEModel(α, γ, H, ijkl, Ψ, B, A1, A2, N, Bfact, f, Df, model.Ψshear,
                     Cx, Cz, keep_cx, keep_cz, f_tw, Df_tw, g, Dg)
    return model
end

length(model::ODEModel{T}) where T<:Real = length(model.Ψ)

"""
    shear(x, model)

Return the wall shear rate of the total flow with coefficients x, relative to laminar flow.
"""
shear(x::Vector{T}, model::ODEModel{T}) where T<:Real = one(T) + dot(x, model.Ψshear)

# vector of wall shear rates of each Ψ[j]
function wall_shear(Ψ::Vector{BasisFunction{T}}) where T<:Real
    m = length(Ψ)
    Ψshear = zeros(T, m)
    for i=1:m
        if Ψ[i].u[1].ejx.waveindex == 0 && Ψ[i].u[1].ekz.waveindex == 0
            dΨudy = yderivative(Ψ[i].u[1])
            Ψshear[i] = Ψ[i].u[1].coeff*(dΨudy.p(1.0)  + dΨudy.p(-1.0))/2
        end
    end
    return Ψshear
end

"""
    shear_function(Ψ)

Return the function shear(x) that computes the wall shear rate, relative to laminar flow.
"""
function shear_function(Ψ::Vector{BasisFunction{T}}) where T<:Real
    Ψshear = wall_shear(Ψ)

    # build and return function shear(x) = 1 + sum x[j] shear(Ψ[j])
    shear(x::Vector{T}) = one(T) + dot(x, Ψshear)
    return shear 
end


"""
    dissipation_term(f, g)

Compute D_ij = < curl(f), curl(g) > for two basis functions.
Expands the curl components to avoid constructing summed BasisComponents.
"""
function dissipation_term(f::BasisFunction{T}, g::BasisFunction{T}) where {T<:Real}
    # f.u[1] = u, f.u[2] = v, f.u[3] = w
    f_dy_u = yderivative(f.u[1])
    f_dz_u = zderivative(f.u[1])
    f_dx_v = xderivative(f.u[2])
    f_dz_v = zderivative(f.u[2])
    f_dx_w = xderivative(f.u[3])
    f_dy_w = yderivative(f.u[3])

    g_dy_u = yderivative(g.u[1])
    g_dz_u = zderivative(g.u[1])
    g_dx_v = xderivative(g.u[2])
    g_dz_v = zderivative(g.u[2])
    g_dx_w = xderivative(g.u[3])
    g_dy_w = yderivative(g.u[3])

    # X-component: <dy w - dz v, dy w - dz v>
    val_x = innerproduct(f_dy_w, g_dy_w) -
            innerproduct(f_dy_w, g_dz_v) -
            innerproduct(f_dz_v, g_dy_w) +
            innerproduct(f_dz_v, g_dz_v)

    # Y-component: <dz u - dx w, dz u - dx w>
    val_y = innerproduct(f_dz_u, g_dz_u) -
            innerproduct(f_dz_u, g_dx_w) -
            innerproduct(f_dx_w, g_dz_u) +
            innerproduct(f_dx_w, g_dx_w)

    # Z-component: <dx v - dy u, dx v - dy u>
    val_z = innerproduct(f_dx_v, g_dx_v) -
            innerproduct(f_dx_v, g_dy_u) -
            innerproduct(f_dy_u, g_dx_v) +
            innerproduct(f_dy_u, g_dy_u)

    return val_x + val_y + val_z
end

# Row of target_ijkl that equals each row of source_ijkl
function embedding_positions(source_ijkl, target_ijkl)
    target = Dict(Tuple(target_ijkl[n, :]) => n for n in axes(target_ijkl, 1))
    positions = Int[]
    for n in axes(source_ijkl, 1)
        key = Tuple(source_ijkl[n, :])
        haskey(target, key) || error("target basis does not contain source mode $key")
        push!(positions, target[key])
    end
    return positions
end

"""
    nested_embedding(source::ODEModel, target::ODEModel)

Return the matrix E for which E*x are the coefficients in target of the velocity field with
coefficients x in source. target must have the same α, γ and contain all basis functions of source.
"""
function nested_embedding(source::ODEModel, target::ODEModel)
    (source.α == target.α && source.γ == target.γ) ||
        throw(ArgumentError("exact embedding requires identical geometry"))
    positions = embedding_positions(source.ijkl, target.ijkl)
    scales = [innerproduct(target.Ψ[i], source.Ψ[j]) /
              innerproduct(target.Ψ[i], target.Ψ[i]) for (j, i) in enumerate(positions)]
    return sparse(positions, collect(1:length(source)), scales, length(target), length(source))
end

"""
    build_dissipation_matrix(model)
    build_dissipation_matrix(Ψ)

Constructs the matrix D where D_ij = < curl(Ψi), curl(Ψj) >
"""
function build_dissipation_matrix(Ψ::Vector{BasisFunction{T}}) where T<:Real
    m = length(Ψ)
    D = zeros(T, m, m)
    Threads.@threads for j in 1:m
        for i in 1:j
            val = dissipation_term(Ψ[i], Ψ[j])
            D[i, j] = val
            D[j, i] = val
        end
    end
    return D
end
build_dissipation_matrix(model::ODEModel) = build_dissipation_matrix(model.Ψ)

"""
    dissipation_function(Ψ)

Return the function dissipation(x) that computes the dissipation rate, relative to laminar flow.
"""
function dissipation_function(Ψ::Vector{BasisFunction{T}}) where T<:Real
    D = build_dissipation_matrix(Ψ)
    # build and return function dissipation(x) = 1 + x D x
    dissipation(x::Vector{T}) = one(T) + dot(x, D*x)
    return dissipation
end

"""
  `cnab2(x₀, odemodel, R, Δt, Nsteps, nsave)`

Integrate odemodel in time using 2nd-order Crank-Nicolson, Adams-Bashforth time stepping
from initial condition x₀ at Reynolds number R, taking Nsteps steps of length Δt, and
saving every nsave-th time step. Return t and x(t) in vector t, matrix X, where
t[n] = (n-1)*nsave*Δt and X[n,:] = x(t[n]), starting with t[1] = 0 and X[1,:] = x₀.
"""
function cnab2(x₀, odemodel, R, Δt, Nsteps, nsave; verbosity=0)

    A = odemodel.A1 + (1/R)*odemodel.A2
    N = odemodel.N

    LHS_linear = odemodel.B - (Δt/2)*A
    RHS_linear = odemodel.B + (Δt/2)*A

    LHS_lu = lu(LHS_linear)

    xn  = x₀      # xⁿ
    Nxn1 = N(x₀)  # N(xⁿ⁻¹)
    Nxn  = N(x₀)  # N(xⁿ)

    Nsave = Nsteps÷nsave # total number of saved steps (+ 1 for step zero)

    X = zeros(Nsave+1, length(x₀))
    t = (0:Nsave)*(nsave*Δt)

    X[1,:] = x₀

    k = 2
    for n = 1:Nsteps
        verbosity > 0 && n % 10 == 0 && print("$n ")
        Nxn1 .= Nxn    # shift previous N(xⁿ) to N(xⁿ⁻¹)
        Nxn .= N(xn)   # calculate N(xⁿ)
        xn = LHS_lu\(RHS_linear*xn + (3Δt/2)*Nxn - (Δt/2)*Nxn1)

        if n % nsave == 0
            X[k,:] = xn
            k += 1
        end
    end
    t,X
end

"""
    is_tw(model)

Return true if model was built with tw=true and so has the traveling-wave fields.
"""
is_tw(model::ODEModel) = model.Cx !== nothing && model.Cz !== nothing

"""
    apply_symmetry(σ::Symmetry, model::ODEModel, x::AbstractVector)

Apply symmetry σ to coefficient vector x. All supported symmetries act diagonally:
each basis element maps to ±itself, so the result is a sign-flipping of some coefficients.
"""
function apply_symmetry(σ::Symmetry, model::ODEModel, x::AbstractVector)
    return [symmetry_sign(model.ijkl[n, :], σ) * x[n] for n in eachindex(x)]
end

"""
    apply_continuous_shift(x, model, ax, az)

Apply a continuous phase shift τ_{ax,az} to coefficient vector x, translating
the flow field by (ax*Lx, az*Lz) in the streamwise and spanwise directions.

Under an x-translation by ax, mode pairs (n, n') with ijkl indices j_n = -j_{n'} ≠ 0
rotate with angle φ = 2π|j|ax:
- i=3 (Ψw ∝ Ejx[j]): R(+φ)  i.e. y_n =  cos(φ)*x_n - sin(φ)*x_{n'}
- i=4,5,6 (Ψu ∝ Ejx[-j]): R(-φ) i.e. y_n =  cos(φ)*x_n + sin(φ)*x_{n'}

Under a z-translation by az, mode pairs with k_n = -k_{n'} ≠ 0 rotate with ψ = 2π|k|az:
- i=1 (Ψu ∝ Ekz[k]): R(+ψ)
- i=2,5,6 (Ψu or Ψw ∝ Ekz[k] with cos-leading partner): R(-ψ)
"""
function apply_continuous_shift(x::AbstractVector, model::ODEModel, ax::Real, az::Real)
    ijkl = model.ijkl
    m = size(ijkl, 1)

    # Build a lookup: (i,j,k,l) => row index
    idx_dict = Dict{NTuple{4,Int}, Int}()
    for n in 1:m
        idx_dict[(ijkl[n,1], ijkl[n,2], ijkl[n,3], ijkl[n,4])] = n
    end

    y = copy(x)

    # --- X-shift: rotate pairs sharing (i, |j|, k, l) ---
    processed = fill(false, m)
    for n in 1:m
        processed[n] && continue
        i, j, k, l = ijkl[n,1], ijkl[n,2], ijkl[n,3], ijkl[n,4]
        j == 0 && continue
        key = (i, -j, k, l)
        haskey(idx_dict, key) || continue
        np = idx_dict[key]

        φ = 2π * abs(j) * ax
        cφ, sφ = cos(φ), sin(φ)
        # n_pos = index of the j>0 mode (uses Ejx[j]=sin in basisSet for i=3,
        #         or Ejx[-j]=cos for i=4,5,6)
        n_pos = j > 0 ? n : np
        n_neg = j > 0 ? np : n

        if i == 3  # R(+φ): sin-leading (Ejx[j] for j>0)
            y[n_pos] =  cφ * x[n_pos] - sφ * x[n_neg]
            y[n_neg] =  sφ * x[n_pos] + cφ * x[n_neg]
        else       # i=4,5,6 — R(-φ): cos-leading (Ejx[-j] for j>0)
            y[n_pos] =  cφ * x[n_pos] + sφ * x[n_neg]
            y[n_neg] = -sφ * x[n_pos] + cφ * x[n_neg]
        end
        processed[n]  = true
        processed[np] = true
    end

    # --- Z-shift: rotate pairs sharing (i, j, |k|, l), applied to y ---
    x_mid = y
    z = copy(x_mid)
    fill!(processed, false)
    for n in 1:m
        processed[n] && continue
        i, j, k, l = ijkl[n,1], ijkl[n,2], ijkl[n,3], ijkl[n,4]
        k == 0 && continue
        key = (i, j, -k, l)
        haskey(idx_dict, key) || continue
        np = idx_dict[key]

        ψ = 2π * abs(k) * az
        cψ, sψ = cos(ψ), sin(ψ)
        n_pos = k > 0 ? n : np
        n_neg = k > 0 ? np : n

        if i == 1  # R(+ψ): sin-leading (Ekz[k] for k>0)
            z[n_pos] =  cψ * x_mid[n_pos] - sψ * x_mid[n_neg]
            z[n_neg] =  sψ * x_mid[n_pos] + cψ * x_mid[n_neg]
        else       # i=2,5,6 — R(-ψ): cos-leading
            z[n_pos] =  cψ * x_mid[n_pos] + sψ * x_mid[n_neg]
            z[n_neg] = -sψ * x_mid[n_pos] + cψ * x_mid[n_neg]
        end
        processed[n]  = true
        processed[np] = true
    end

    return z
end

"""
    g_tw_with_ref(model, xref)

Return the function g(xi, R) whose zeros xi = [x; (cx); (cz)] are traveling waves. The first
m = length(model) elements of g are the residual of f_tw(x, cx, cz, R) = 0. The phase conditions
dot(Cx*xref, x-xref) = 0 and dot(Cz*xref, x-xref) = 0 follow, one for each unknown wave speed, as in
Channelflow. xref is usually the initial guess of the search.
"""
function g_tw_with_ref(model::ODEModel, xref::AbstractVector)
    model.Cx === nothing && error("model has no TW operators (Cx)")
    model.Cz === nothing && error("model has no TW operators (Cz)")

    m = length(model.Ψ)
    length(xref) == m || error("xref must have length $m")

    ex = model.keep_cx ? (model.Cx * xref) : nothing
    ez = model.keep_cz ? (model.Cz * xref) : nothing

    return function (xi::AbstractVector, R::Real)
        x, cx, cz = extract_components(xi, model)

        gx = residual(model, x, cx, cz, R)

        dim = m + (model.keep_cx ? 1 : 0) + (model.keep_cz ? 1 : 0)
        g_full = zeros(eltype(gx), dim)
        g_full[1:m] = gx

        idx = m
        if model.keep_cx
            idx += 1
            g_full[idx] = dot(ex, x - xref)
        end
        if model.keep_cz
            idx += 1
            g_full[idx] = dot(ez, x - xref)
        end

        return g_full
    end
end

"""
    Dg_tw_with_ref(model, xref)

Return the function Dg(xi, R), the derivative of the g(xi, R) returned by `g_tw_with_ref`.
"""
function Dg_tw_with_ref(model::ODEModel, xref::AbstractVector)
    model.Cx === nothing && error("model has no TW operators (Cx)")
    model.Cz === nothing && error("model has no TW operators (Cz)")

    m = length(model.Ψ)
    length(xref) == m || error("xref must have length $m")

    ex = model.keep_cx ? (model.Cx * xref) : nothing
    ez = model.keep_cz ? (model.Cz * xref) : nothing

    return function (xi::AbstractVector, R::Real)
        x, cx, cz = extract_components(xi, model)

        Jx = jacobian(model, x, cx, cz, R)

        m_rows = m + (model.keep_cx ? 1 : 0) + (model.keep_cz ? 1 : 0)
        m_cols = length(xi)

        Dg_matrix = zeros(eltype(Jx), m_rows, m_cols)
        Dg_matrix[1:m, 1:m] = Jx

        if m_cols == m + 2
            Dg_matrix[1:m, m+1] = model.Cx * x
            Dg_matrix[1:m, m+2] = model.Cz * x
        elseif m_cols == m + 1
            if model.keep_cx && !model.keep_cz
                Dg_matrix[1:m, m+1] = model.Cx * x
            elseif !model.keep_cx && model.keep_cz
                Dg_matrix[1:m, m+1] = model.Cz * x
            else
                error("ambiguous xi length for phase constraints")
            end
        elseif m_cols != m
            error("xi has invalid length")
        end

        row = m
        if model.keep_cx
            row += 1
            Dg_matrix[row, 1:m] = ex'
        end
        if model.keep_cz
            row += 1
            Dg_matrix[row, 1:m] = ez'
        end

        return Dg_matrix
    end
end

"""
    g_rpo_with_ref(model, R, σ, xref)

Return functions g(xi), Dg(xi) whose zeros xi are relative periodic orbits at Reynolds number R.

The unknown vector xi = [x0; (ax); (az); T], where ax and az are the continuous
streamwise/spanwise phase shifts accumulated over one period (present only when
`model.keep_cx` / `model.keep_cz` are true). The residual is:

    g[1:m]   = τ_{ax,az}(σ(φ_R(x0, T))) - x0   # orbit closing with drift
    g[m+1]   = ⟨f(x0), x0 - xref⟩               # Lust time-phase condition
    g[m+2]   = ⟨Cx·xref, x0 - xref⟩             # x-phase condition (if keep_cx)
    g[m+3]   = ⟨Cz·xref, x0 - xref⟩             # z-phase condition (if keep_cz)

τ_{ax,az} is the continuous phase shift applied via `apply_continuous_shift`.
`xref` is fixed to the initial guess and not updated during the Newton solve.

Load OrdinaryDiffEqTsit5 or DifferentialEquations first, for `integrate_flow`.
"""
function g_rpo_with_ref(model::ODEModel, R::Real, σ::Symmetry, xref::AbstractVector)
    m = length(model)
    length(xref) == m || error("xref must have length $m")

    ex = model.keep_cx ? (model.Cx * xref) : nothing
    ez = model.keep_cz ? (model.Cz * xref) : nothing
    n_phase = (model.keep_cx ? 1 : 0) + (model.keep_cz ? 1 : 0)
    n_rows  = m + 1 + n_phase

    function g(xi::AbstractVector)
        x0  = xi[1:m]
        idx = m
        ax  = model.keep_cx ? (idx += 1; xi[idx]) : zero(eltype(xi))
        az  = model.keep_cz ? (idx += 1; xi[idx]) : zero(eltype(xi))
        T   = xi[idx + 1]

        # Tight tolerances, so that a small residual means the orbit itself closes and Dg is accurate
        sol   = integrate_flow(model, x0, (0.0, T); R=R, saveat=T, reltol=1e-10, abstol=1e-10)
        x_end = sol.u[end]
        x_ret = apply_continuous_shift(apply_symmetry(σ, model, x_end), model, ax, az)

        g_full      = zeros(eltype(xi), n_rows)
        g_full[1:m] = x_ret .- x0

        row = m
        g_full[row += 1] = dot(model.f(x0, R), x0 .- xref)
        if model.keep_cx
            g_full[row += 1] = dot(ex, x0 .- xref)
        end
        if model.keep_cz
            g_full[row += 1] = dot(ez, x0 .- xref)
        end
        return g_full
    end

    Dg(xi) = Df_finitediff(g, xi)
    return g, Dg
end

"""
    power_input(model, x)

Return the power input I = 1 + <du/dy>_wall, relative to laminar flow. Same as `shear(x, model)`.
"""
power_input(model, x) = shear(x, model)

"""
    dissipation_rate(D_matrix, x)

Return the dissipation rate D = 1 + ||curl(u)||^2 / Volume, relative to laminar flow, given
D_matrix = build_dissipation_matrix(model).
"""
dissipation_rate(D_matrix::AbstractMatrix, x::Vector) = 1.0 + dot(x, D_matrix * x)
