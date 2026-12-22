@testset "Galerkin structural and liftability diagnostics" begin
    H = [sx * sy * sz, sz * tx * tz]

    T = Rational{BigInt}
    exact_ijkl = basisIndices(1, 1, 3, H)
    exact_basis = basisSet(T(1), T(2), exact_ijkl; normalize = false)
    exact_N = zeros(T, 17, 17, 17)
    for j in 1:17, k in 1:17
        advective_term = dotgrad(exact_basis[j], exact_basis[k])
        for i in 1:17
            exact_N[i, j, k] = -innerproduct(exact_basis[i], advective_term)
        end
    end
    @test exact_N == -permutedims(exact_N, (3, 2, 1))
    exact_x = T.(1:17) ./ 17
    @test sum(exact_x[i] * exact_N[i, j, k] * exact_x[j] * exact_x[k]
              for i in 1:17, j in 1:17, k in 1:17) == 0

    model = ODEModel(1.0, 2.0, 1, 1, 3, H; normalize = false)
    identity = structural_identity_report(model)

    @test identity.skew_defect < 2e-13
    @test identity.fourier_violations == 0
    @test all(iszero, values(identity.symmetry_violations))
    @test identity.A1_horizontal_block_violations == 0
    @test identity.A2_horizontal_block_violations == 0
    @test identity.B_horizontal_block_violations == 0

    x = collect(range(-0.2, 0.3; length = length(model)))
    energies = roll_streak_wave_energies(model, x)
    @test energies.roll + energies.streak + energies.wave ≈ energies.total
    @test sum(values(horizontal_energies(model, x))) ≈ energies.total
    @test dot(x, model.N(x)) < 2e-14

    transfers = aggregate_nonlinear_transfers(model, x)
    @test sum(values(transfers)) ≈ dot(x, model.N(x)) atol = 1e-14
    @test cumulative_transfer_fraction(transfers)[end] ≈ 1

    target = ODEModel(1.0, 2.0, 1, 1, 4, H; normalize = false)
    diagnostics = liftability_diagnostics(model, target, zeros(length(model)), 200.0)
    @test diagnostics.retained_weak_residual == 0
    @test diagnostics.leakage_norm == 0
    @test diagnostics.predicted_correction_norm == 0
    @test length(diagnostics.unresolved) == length(target) - length(model)
end
