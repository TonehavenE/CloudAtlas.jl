function dense_quadratic_reference(Ψ; tol = 1e-15)
    m = length(Ψ)
    dense = zeros(eltype(Ψ[1].u[1].p.coeffs), m, m, m)
    for j in 1:m, k in 1:m
        product = dotgrad(Ψ[j], Ψ[k])
        for i in 1:m
            value = -innerproduct(Ψ[i], product)
            dense[i, j, k] = abs(value) > tol ? value : zero(value)
        end
    end
    return SparseBilinear(dense)
end

@testset "sparse-direct ODEModel quadratic assembly" begin
    sx_local = Symmetry(-1, 1, 1)
    sy_local = Symmetry(1, -1, 1)
    sz_local = Symmetry(1, 1, -1)
    tx_local = Symmetry(1, 1, 1, 1//2, 0//1)
    tz_local = Symmetry(1, 1, 1, 0//1, 1//2)
    H = [sx_local * sy_local * sz_local, sz_local * tx_local * tz_local]
    for rung in ((1, 1, 3), (1, 2, 3), (1, 3, 5))
        @testset "J$(rung[1])K$(rung[2])L$(rung[3])" begin
            ijkl = basisIndices(rung..., H)
            Ψ = basisSet(1.0, 2.0, ijkl; normalize = false)
            direct = CloudAtlas.build_quadratic_operator(Ψ; show_progress = false)
            reference = dense_quadratic_reference(Ψ)

            direct_entries = Dict(Tuple(direct.ijk[row, :]) => direct.val[row]
                                  for row in eachindex(direct.val))
            reference_entries = Dict(Tuple(reference.ijk[row, :]) => reference.val[row]
                                     for row in eachindex(reference.val))
            @test Set(keys(direct_entries)) == Set(keys(reference_entries))
            @test all(key -> direct_entries[key] == reference_entries[key],
                      keys(reference_entries))

            Random.seed!(917 + sum(rung))
            x = randn(length(Ψ))
            y = randn(length(Ψ))
            @test direct(x, y) == reference(x, y)
            @test derivative(direct, x) == derivative(reference, x)
        end
    end

    source = read(joinpath(pkgdir(CloudAtlas), "src", "ODEModels.jl"), String)
    @test occursin("N = build_quadratic_operator(Ψ)", source)
    @test !occursin(r"zeros\([^\n]*m\s*,\s*m\s*,\s*m", source)
end
